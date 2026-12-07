package ReleaseTools;
use v5.36;
use Exporter 'import';
use File::Spec;
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Temp qw(tempfile);
use version ();
our @EXPORT_OK = qw(read_file metadata documentation_plan render apply_plan changed_files next_version);

sub read_file ($path,$raw = 0) {
    die "Refusing non-regular/symlink input: $path\n" if -l $path || !-f $path;
    open my $f,'<:raw',$path or die "$path: $!";
    local $/;
    my $text = <$f> // '';
    $text =~ s/\r\n/\n/g unless $raw;
    return $text;
}
sub metadata ($root,$override = undef) {
    my $source = read_file("$root/lib/Math/Rmath.pm");
    my @versions = $source =~ /^our \$VERSION = '((?:0|[1-9]\d*)\.\d{2})';$/mg;
    die "Expected one authoritative two-place decimal VERSION\n" unless @versions == 1;
    my $make = read_file("$root/Makefile.PL");
    my ($author) = $make =~ /^\s*AUTHOR => '([^']+)',/m;
    my ($minimum) = $make =~ /^\s*MIN_PERL_VERSION => '([^']+)',/m;
    die "Cannot read literal author/minimum Perl from Makefile.PL\n" unless $author && $minimum;
    my $r = read_file("$root/vendor/R/VERSION");
    $r =~ s/\s+\z//;
    die "Invalid pinned R version\n" unless $r =~ /\A\d+\.\d+\.\d+\z/;
    my $perl = version->parse($minimum)->normal;
    $perl =~ s/^v//; $perl =~ s/\.0$//;
    return {MODULE_VERSION=>$override // $versions[0], AUTHOR=>$author,
        R_VERSION=>$r, MIN_PERL=>$perl,
        NEXT_VERSION=>next_version($override // $versions[0])};
}
sub next_version ($v) {
    my ($major,$minor) = split /\./,$v;
    return $minor == 99 ? ($major+1).'.00' : $major.'.'.sprintf('%02d',$minor+1);
}
sub render ($text,$values) {
    $text =~ s/\{\{([A-Za-z_][A-Za-z0-9_]*)\}\}/
        exists($values->{$1}) ? $values->{$1} : die("Unknown template token $1\n")/ge;
    die "Unresolved template token\n" if $text =~ /\{\{|\}\}/;
    return $text;
}
sub managed ($root,$path,$name,$body) {
    my $text = read_file("$root/$path");
    my $start = "<!-- BEGIN RMATH:$name -->";
    my $end = "<!-- END RMATH:$name -->";
    my $starts = () = $text =~ /\Q$start\E/g;
    my $ends = () = $text =~ /\Q$end\E/g;
    die "Expected exactly one managed $name block in $path\n" unless $starts == 1 && $ends == 1;
    $text =~ s/\Q$start\E\n.*?\Q$end\E/$start\n$body\n$end/s
        or die "Malformed managed block in $path\n";
    return [$path,$text];
}
sub documentation_plan ($root,$m) {
    my $v = $m->{MODULE_VERSION};
    my @plan = (['README.md',render(read_file("$root/maint/templates/README.md.in"),$m)]);
    push @plan, managed($root,'docs/API.md','release',
        "**Module:** Math::Rmath $v · **Vendored Mathlib:** R $m->{R_VERSION} · **Perl:** $m->{MIN_PERL}+");
    push @plan, managed($root,'docs/DESIGN.md','release',
        "**Scope:** Perl distribution $v, standalone Mathlib from R $m->{R_VERSION}.");
    push @plan, managed($root,'CONTRIBUTION.md','release',
        "**Current release preparation:** $v");
    push @plan, managed($root,'docs/RELEASING.md','release',
        "The current distribution version is **$v**; see [its release checklist](RELEASE-$v.md).");
    push @plan, managed($root,'docs/RELEASING.md','versioning',
        render(read_file("$root/maint/templates/versioning.md.in"),$m) =~ s/\n\z//r);
    # Merge two managed regions in one document, without losing the first edit.
    my $versioning = pop @plan;
    my $release = pop @plan;
    my ($block) = $versioning->[1] =~ /(<!-- BEGIN RMATH:versioning -->.*?<!-- END RMATH:versioning -->)/s;
    $release->[1] =~ s/<!-- BEGIN RMATH:versioning -->.*?<!-- END RMATH:versioning -->/$block/s;
    push @plan,$release;
    push @plan, managed($root,'docs/RELEASING.md','release-commands',
        "```sh\n# Run only when you intend to tag/push/publish:\n".
        "git tag -a v$v -m \"Math::Rmath $v\"\ngit push origin v$v\n".
        "# Optional maintainer uploader, after all release gates:\n".
        "cpan-upload Math-Rmath-$v.tar.gz\n```");
    my $commands = pop @plan;
    my $guide = pop @plan;
    my ($command_block) = $commands->[1] =~ /(<!-- BEGIN RMATH:release-commands -->.*?<!-- END RMATH:release-commands -->)/s;
    $guide->[1] =~ s/<!-- BEGIN RMATH:release-commands -->.*?<!-- END RMATH:release-commands -->/$command_block/s;
    push @plan,$guide;
    push @plan, managed($root,'docs/VERIFICATION.md','release',
        "The current distribution version is **$v**; see [RELEASE-$v](RELEASE-$v.md).\n".
        "Actual results below are historical evidence; regeneration does not update or certify them.");
    my $workflow = read_file("$root/maint/templates/github-actions.yml");
    push @plan,['.github/workflows/perl-rmath.yml',$workflow];
    # Only mirror into the known monorepo layout, never an arbitrary parent.
    my $workspace = File::Spec->rel2abs("$root/../..");
    if (-f "$workspace/pnpm-workspace.yaml" &&
            -f "$workspace/perl/Math-Rmath/lib/Math/Rmath.pm") {
        push @plan,['../../.github/workflows/perl-rmath.yml',$workflow];
    }
    return @plan;
}
sub changed_files ($root,$plan) {
    return grep {
        my $file = "$root/$_->[0]";
        !-e $file || read_file($file) ne $_->[1]
    } @$plan;
}

# Plans use logical LF text for comparisons. Preserve an existing document's
# newline style when writing; generated workflow mirrors share the template's
# style, and missing generated files inherit their source template's style.
sub output_bytes ($root,$relative,$content) {
    my $template = $relative eq 'README.md' ? 'maint/templates/README.md.in' :
        $relative =~ m{(?:\A|/)\.github/workflows/perl-rmath\.yml\z} ?
            'maint/templates/github-actions.yml' :
        $relative =~ m{\Adocs/RELEASE-[^/]+\.md\z} ?
            'maint/templates/release-checklist.md.in' : undef;
    my $path = "$root/$relative";
    my $style = $relative =~ m{(?:\A|/)\.github/workflows/perl-rmath\.yml\z} ?
        "$root/$template" :
        -f $path ? $path : defined($template) ? "$root/$template" : undef;
    my $newline = "\n";
    if (defined $style) {
        my $original = read_file($style,1);
        ($newline) = $original =~ /(\r?\n)/;
        $newline //= "\n";
    }
    $content =~ s/\r?\n/\n/g;
    $content =~ s/\n/\r\n/g if $newline eq "\r\n";
    return $content;
}
sub apply_plan ($root,$plan) {
    my @changes = changed_files($root,$plan);
    my (@staged,@installed);
    eval {
        for my $entry (@changes) {
            my ($relative,$content) = @$entry;
            my $path = "$root/$relative";
            die "Refusing non-regular/symlink output: $path\n"
                if -l $path || (-e $path && !-f $path);
            my $dir = dirname($path);
            # Refuse symlink ancestors, not just a symlink target.
            my $ancestor = $dir;
            while ($ancestor ne $root && length($ancestor) && $ancestor ne dirname($ancestor)) {
                die "Symlink ancestor: $ancestor\n" if -l $ancestor;
                $ancestor = dirname($ancestor);
            }
            make_path($dir) unless -d $dir;
            $content = output_bytes($root,$relative,$content);
            my ($f,$temporary) = tempfile('.rmath-release-XXXXXX',DIR=>$dir,UNLINK=>0);
            push @staged,[$path,$temporary,-e $path ? read_file($path,1) : undef];
            binmode $f;
            print {$f} $content or die "$temporary: $!";
            close $f or die "$temporary: $!";
            chmod((-e $path ? (stat($path))[2]&0777 : 0644),$temporary) or die "chmod: $!";
        }
        for my $entry (@staged) {
            rename($entry->[1],$entry->[0]) or die "rename $entry->[0]: $!";
            push @installed,$entry;
        }
        1;
    } or do {
        my $error = $@;
        for my $entry (reverse @installed) {
            if (defined $entry->[2]) {
                open my $f,'>:raw',$entry->[0] or die "$error; rollback $entry->[0]: $!";
                print {$f} $entry->[2] or die "$error; rollback write: $!";
                close $f or die "$error; rollback close: $!";
            } else { unlink $entry->[0] or die "$error; rollback unlink: $!"; }
        }
        unlink $_->[1] for grep { -f $_->[1] } @staged;
        die $error;
    };
    return @changes;
}
1;
