package App::PPerlbrew::Runtime;
use strict;
use warnings;
use App::PPerlbrew::TempDir ();
use Fcntl qw(LOCK_EX);
use App::PPerlbrew::Util qw(absolute_path);
use App::PPerlbrew::HTTP qw(http_download);
use App::PPerlbrew::Path ();

# A PetaPerl release name can have a different digest on each architecture.
# PerlOnJava entries use '*' because the JAR is built on the installing host.
sub catalog {
    my $arch = `uname -m`;
    chomp $arch;
    open my $fh, '<', "$App::PPerlbrew::Util::SHARE_DIR/releases" or die "Cannot open release catalog: $!";
    my %releases;
    while (<$fh>) {
        next if /^\s*(?:#|$)/;
        my ($name, $platform, $digest, $url, $commit) = split;
        next unless $platform eq '*' || ($^O eq 'linux' && $arch eq $platform);
        $releases{$name} = { digest => $digest, url => $url, commit => $commit };
    }
    return \%releases;
}

sub fetch_release {
    my ($app, $name) = @_;
    my $release = catalog()->{$name}
        or die "Unknown release $name for this machine. See 'pperlbrew available'.\n";
    my $dir = $app->root->dists->mkpath;
    my ($leaf) = $release->{url} =~ m{/([^/]+)$};
    $leaf = "$name.tar.gz" if $name =~ /^jperl-/;
    my $cached = $dir->child($leaf)->stringify;
    # Verify both cached and freshly fetched bytes. Keep a forced refresh
    # on the cache filesystem so it can replace the old copy in one rename.
    my $temp;
    my $path = $cached;
    if (!-f $cached || $app->{force}) {
        $temp = App::PPerlbrew::TempDir->new("$dir");
        my $download = App::PPerlbrew::Path->new("$temp", $leaf);
        print "Fetching $release->{url}\n" unless $app->{quiet};
        my $error = http_download($release->{url}, $download);
        die "$error\n" if $error;
        $path = "$download";
    }
    # Read through stdin so sha256sum emits the same format for every filename.
    my $quoted = App::PPerlbrew::Util::shell_quote($path);
    my $sum = `sha256sum < $quoted`;
    die "Cannot checksum $path\n" if $?;
    my ($digest) = split / /, $sum;
    die "Checksum mismatch for $path. Use --force to fetch a fresh copy.\n"
        unless $digest eq $release->{digest};
    if ($path ne $cached) {
        rename($path, $cached) or die "Cannot cache $cached: $!";
    }
    return $cached;
}

sub copy_program {
    my ($src, $dst) = @_;
    system('cp', '--', "$src", "$dst") == 0 or die "Cannot copy $src to $dst\n";
    chmod 0755, $dst or die "Cannot make $dst executable: $!";
}

sub build_jperl {
    my ($app, $source, $version, $tree) = @_;
    my $build_dir = $app->builddir->mkpath;
    my $build = App::PPerlbrew::TempDir->new("$build_dir");
    system('tar', '-xzf', $source, '-C', "$build", '--strip-components=1') == 0
        or die "Cannot unpack PerlOnJava source.\n";

    local $ENV{PERLONJAVA_SOURCE_COMMIT} = catalog()->{"jperl-$version"}{commit};
    my @tasks = $app->{notest} ? () : ('test');
    # PerlOnJava 5.44.0 ships build.gradle without the wrapper.
    my @gradle = -f "$build/gradlew" ? ('sh', "$build/gradlew") : ('gradle');
    my $init = "$App::PPerlbrew::Util::SHARE_DIR/perlonjava.gradle";
    system(@gradle, '-p', "$build", '--init-script', $init, '--no-daemon', '--max-workers=4', @tasks, 'shadowJar') == 0
        or die "PerlOnJava build failed. Check Gradle and the release's JDK requirements (5.44.0 needs gradle on PATH).\n";

    mkdir "$tree/lib" or die $!;
    system('cp', '--', "$build/target/perlonjava-$version.jar", "$tree/lib/perlonjava-$version.jar") == 0
        or die "Cannot install the built PerlOnJava JAR: $!";
    copy_program("$build/$_", "$tree/bin/$_") for qw(jperl jcpan jperldoc jprove);
    # jcpan, jperldoc and jprove look for their Perl entry points in bin/
    # relative to the launcher, hence the second bin/ in the installed tree.
    mkdir "$tree/bin/bin" or die $!;
    copy_program("$build/src/main/perl/bin/$_", "$tree/bin/bin/$_") for qw(cpan perldoc prove);
}

sub record_version {
    my ($tree, $family) = @_;
    # .version records the interpreter's Perl compatibility version ($]).
    # PetaPerl's own release number serves a different purpose in the catalog.
    open my $probe, '-|', "$tree/bin/$family", '-e', 'print "pperlbrew:$]"'
        or die "Cannot run $family: $!";
    my $output = do { local $/; <$probe> };
    my $success = close $probe;
    my ($version) = defined $output ? $output =~ /\Apperlbrew:(\d+\.\d+)\z/ : ();
    die "The staged $family interpreter failed its execution check.\n"
        unless $success && defined $version;

    my $path = "$tree/.version";
    open my $fh, '>', $path or die "Cannot open $path: $!";
    print {$fh} $version or die "Cannot write $path: $!";
    close $fh or die "Cannot close $path: $!";
}

# Builds run concurrently. Serialize only the final name check and renames.
# A force-install briefly moves the previous tree aside because rename cannot
# replace a nonempty directory. Keep that tree recoverable until commit.
sub publish_tree {
    my ($stage, $perls, $name, $force) = @_;
    my $destination = $perls->child($name);
    my $lock_path = "$perls/.install.lock";
    open my $lock, '>>', $lock_path or die "Cannot open $lock_path: $!";
    flock($lock, LOCK_EX) or die "Cannot lock $lock_path: $!";

    my $previous = "$stage/previous";
    my $replacing = -e $destination || -l $destination;
    if ($replacing) {
        die "$name is already installed.\n" unless $force;
        rename($destination, $previous) or die "Cannot move $destination to $previous: $!";
        $stage->unlink_on_destroy(0);
    }
    unless (rename("$stage/new", $destination)) {
        my $error = "$!";
        if ($replacing && !rename($previous, $destination)) {
            die "Cannot publish $destination: $error. Cannot restore $previous: $!. Previous installation kept at $previous.\n";
        }
        $stage->unlink_on_destroy(1);
        die "Cannot publish $destination: $error";
    }
    $stage->unlink_on_destroy(1);
}

sub install {
    my ($app, $dist) = @_;
    my ($family, $version) = $dist =~ /\A(pperl|jperl)-(\d+(?:\.\d+)+)(?:-[A-Za-z0-9._-]+)?\z/
        or die "Specify a version, for example 'pperlbrew install pperl-0.6.25'.\n";
    my $name = ($app->{as} || $dist) . $app->{append};
    $name =~ /\A[A-Za-z0-9][A-Za-z0-9._-]*\z/ or die "Invalid installation name '$name'.\n";
    my $dest = $app->root->perls($name);
    die "$name is already installed.\n" if (-e $dest || -l $dest) && !$app->{force};
    my $source = $app->{from} ? absolute_path($app->{from}) : fetch_release($app, $dist);
    die "Cannot read source for $dist.\n" unless defined $source && -f $source && -r _;

    # Build and probe privately on the destination filesystem. A failed
    # build must leave any existing named installation available.
    my $perls = $app->root->perls->mkpath;
    my $tmp = App::PPerlbrew::TempDir->new("$perls");
    my $tree = "$tmp/new";
    mkdir $tree or die $!;
    mkdir "$tree/bin" or die $!;
    if ($family eq 'jperl') {
        build_jperl($app, $source, $version, $tree);
    } else {
        copy_program($source, "$tree/bin/pperl");
    }
    symlink($family, "$tree/bin/perl") or die $!;
    record_version($tree, $family);
    publish_tree($tmp, $perls, $name, $app->{force});
    print "$name is successfully installed.\n" unless $app->{quiet};
    $app->switch_to($name) if $app->{switch};
}

1;
