package ExtUtils::Configure::Provider;

use 5.008003;
use strict;
use warnings;

use Cwd ();
use DynaLoader ();
use ExtUtils::MM ();
use File::Basename ();
use File::Path ();
use File::Spec ();

our $VERSION = '0.03';

our ($FORMAT, $RECORD, @UP, %GNU_LD, %LINKS_THE_LIBRARY, %LOADED);

BEGIN {
    $FORMAT  = 1;
    $RECORD  = 'Configure.txt';
    @UP      = ('..', '../..', '../../..');
    %GNU_LD  = map { $_ => 1 } qw(linux freebsd openbsd netbsd dragonfly);
    %LINKS_THE_LIBRARY = map { $_ => 1 } qw(MSWin32 cygwin msys android);
}

sub module_path {
    my ($name) = @_;
    return join '/', split /::/, $name;
}

sub dist_name {
    my ($name) = @_;
    return join '-', split /::/, $name;
}

sub _absolute {
    my ($path) = @_;
    my $absolute = Cwd::abs_path($path);
    return defined $absolute ? $absolute : File::Spec->rel2abs($path);
}

sub _version_of {
    my ($file) = @_;
    return unless defined $file && -f $file;
    my $version = MM->parse_version($file);
    return defined $version && $version ne 'undef' ? $version : undef;
}

sub _headers_in {
    my ($dir) = @_;
    my @found = glob File::Spec->catfile($dir, '*.h');
    return [ sort map { File::Basename::basename($_) } @found ];
}

sub write_record {
    my ($file, %given) = @_;
    my $libs = defined $given{libs} ? $given{libs} : '';
    die "ExtUtils::Configure: the libs of a record hold names only, and '$libs' holds a path\n"
        if $libs =~ /(?:\A|\s)-[LI]/;
    my $requires = $given{requires} || {};
    my $text = "ExtUtils::Configure $FORMAT\n"
             . "name $given{name}\n"
             . 'version ' . (defined $given{version} ? $given{version} : 0) . "\n";
    $text .= "header $_\n" for @{ $given{headers} || [] };
    $text .= "requires $_ " . (defined $requires->{$_} && length $requires->{$_} ? $requires->{$_} : 0) . "\n"
        for sort keys %$requires;
    $text .= 'link ' . ($given{link} ? 1 : 0) . "\n";
    $text .= "libs $libs\n";
    my $dir = File::Basename::dirname($file);
    File::Path::mkpath($dir) unless -d $dir;
    open my $fh, '>', $file or die "cannot write $file: $!";
    binmode $fh;
    print {$fh} $text;
    close $fh or die "cannot close $file: $!";
    return $file;
}

sub read_record {
    my ($file) = @_;
    open my $fh, '<', $file or die "cannot read $file: $!";
    my @lines = <$fh>;
    close $fh;
    s/\r?\n\z// for @lines;
    my $first = shift @lines;
    die "ExtUtils::Configure: $file is not a record of ExtUtils::Configure\n"
        unless defined $first && $first =~ /\AExtUtils::Configure (\d+)\z/;
    my $format = $1;
    die "ExtUtils::Configure: $file is format $format and this ExtUtils::Configure reads "
      . "format $FORMAT: a newer ExtUtils::Configure is needed\n"
        if $format > $FORMAT;
    my %record = (format => $format, headers => [], requires => {}, link => 0, libs => '');
    for my $line (@lines) {
        my ($key, $value) = split / /, $line, 2;
        next unless defined $key && length $key;
        $value = '' unless defined $value;
        if ($key eq 'header') {
            push @{ $record{headers} }, $value;
        }
        elsif ($key eq 'requires') {
            my ($module, $floor) = split ' ', $value;
            $record{requires}{$module} = defined $floor ? $floor : 0 if defined $module;
        }
        elsif ($key eq 'name' || $key eq 'version' || $key eq 'libs') {
            $record{$key} = $value;
        }
        elsif ($key eq 'link') {
            $record{link} = $value ? 1 : 0;
        }
    }
    return \%record;
}

sub _sibling {
    my ($name, %given) = @_;
    my $dist = dist_name($name);
    my $last = lc((split /::/, $name)[-1]);
    my @candidates;
    if (defined $given{sibling} && length $given{sibling}) {
        (my $below = $given{sibling}) =~ s{\A(?:\.\.?/)+}{};
        @candidates = ($below);
    }
    else {
        @candidates = ("$dist/include", "$dist/include/$last");
    }
    my $from = defined $given{from} ? $given{from} : '.';
    my $here = _absolute($from);
    for my $up (@UP) {
        my @dirs = grep { -d $_ } map { File::Spec->catdir($from, $up, split m{/}, $_) } @candidates;
        next unless @dirs;
        my $root = _absolute(File::Spec->catdir($from, $up, (split m{/}, $candidates[0])[0]));
        next if $root eq $here;
        if (defined $given{header}) {
            @dirs = grep { -f File::Spec->catfile($_, $given{header}) } @dirs;
            next unless @dirs;
        }
        @dirs = map { _absolute($_) } @dirs;
        my %provider = (
            name     => $name,
            from     => 'sibling',
            root     => $root,
            dir      => $dirs[0],
            dirs     => \@dirs,
            version  => _version_of(File::Spec->catfile($root, 'lib', split(m{/}, module_path($name) . '.pm'))),
            requires => {},
            link     => 0,
            libs     => '',
        );
        my $record = File::Spec->catfile($root, 'Install', $RECORD);
        if (-f $record) {
            my $read = read_record($record);
            @provider{qw(requires link libs)} = @$read{qw(requires link libs)};
        }
        $provider{headers} = _headers_in($dirs[0]);
        return \%provider;
    }
    return;
}

sub _installed_record {
    my ($name, %given) = @_;
    for my $inc (grep { defined && !ref } @{ $given{inc} || \@INC }) {
        my $file = File::Spec->catfile($inc, split(m{/}, module_path($name)), 'Install', $RECORD);
        next unless -f $file;
        my $read = read_record($file);
        my $dir  = _absolute(File::Basename::dirname($file));
        return {
            name     => $name,
            from     => 'record',
            dir      => $dir,
            dirs     => [$dir],
            version  => $read->{version},
            headers  => $read->{headers},
            requires => $read->{requires},
            link     => $read->{link},
            libs     => $read->{libs},
            inc      => $inc,
        };
    }
    return;
}

sub _include_dirs {
    my ($flags) = @_;
    my @dirs;
    while ($flags =~ /-I\s*(?:"([^"]+)"|(\S+))/g) {
        push @dirs, defined $1 ? $1 : $2;
    }
    return @dirs;
}

sub _installed_files {
    my ($name, %given) = @_;
    my @inc = grep { defined && !ref } @{ $given{inc} || \@INC };
    for my $inc (@inc) {
        my $file = File::Spec->catfile($inc, split(m{/}, module_path($name)), 'Install', 'Files.pm');
        next unless -f $file;
        my $package = "${name}::Install::Files";
        my $path = File::Spec->rel2abs($file);
        $LOADED{$path} ||= do {
            local @INC = @inc;
            local ($@, $!);
            do $path;
        };
        next unless $LOADED{$path};
        my (@deps, $flags, $libs);
        {
            no strict 'refs';
            @deps = eval { $package->deps };
            @deps = @{"${package}::deps"} if $@;
            my $inline = eval { $package->Inline('C') };
            if (ref $inline eq 'HASH') {
                ($flags, $libs) = @$inline{qw(INC LIBS)};
            }
            else {
                ($flags, $libs) = (${"${package}::inc"}, ${"${package}::libs"});
            }
        }
        $flags = '' unless defined $flags;
        $libs  = '' unless defined $libs;
        my $dir = _absolute(File::Basename::dirname($file));
        my %seen = ($dir => 1);
        my @more = grep { !$seen{$_}++ }
                   map  { _absolute($_) }
                   grep { File::Spec->file_name_is_absolute($_) && -d $_ }
                   _include_dirs($flags);
        my ($module) = grep { -f $_ }
                       map  { File::Spec->catfile($_, split m{/}, module_path($name) . '.pm') } @inc;
        return {
            name     => $name,
            from     => 'files',
            dir      => $dir,
            dirs     => [ $dir, @more ],
            version  => _version_of($module),
            headers  => _headers_in($dir),
            requires => { map { $_ => 0 } @deps },
            link     => length $libs ? 1 : 0,
            libs     => $libs,
            inc      => $inc,
        };
    }
    return;
}

sub find {
    my ($name, %given) = @_;
    my $found = $given{no_sibling} ? undef : _sibling($name, %given);
    $found ||= _installed_record($name, %given);
    $found ||= _installed_files($name, %given);
    return $found;
}

sub _older {
    my ($have, $want) = @_;
    return 0 unless defined $want && length $want && defined $have;
    for ($have, $want) {
        tr/_//d;
        s/[^0-9.].*\z//;
        $_ = 0 unless length;
    }
    return $have < $want ? 1 : 0;
}

sub resolve {
    my ($uses, %given) = @_;
    my (%seen, @found, @problems);
    my @queue = map { [ $_, undef ] } @$uses;
    while (my $next = shift @queue) {
        my ($entry, $for) = @$next;
        my $name = $entry->{name};
        next if $seen{$name}++;
        my $provider = find($name, %given, sibling => $entry->{sibling}, header => $entry->{header});
        my %problem = (name => $name, for => $for, optional => $entry->{optional}, wanted => $entry->{version});
        if (!$provider) {
            push @problems, { %problem, kind => 'missing' };
            next;
        }
        my ($have, $dir) = @$provider{qw(version dir)};
        if (!defined $for && _older(defined $have ? "$have" : undef, defined $entry->{version} ? "$entry->{version}" : undef)) {
            push @problems, { %problem, kind => 'old', have => $have, dir => $dir };
            next;
        }
        if (defined $entry->{header}
            && !grep { -f File::Spec->catfile($_, $entry->{header}) } @{ $provider->{dirs} }) {
            push @problems, { %problem, kind => 'header', header => $entry->{header}, have => $have, dir => $dir };
            next;
        }
        push @found, $provider;
        push @queue, map { [ { name => $_, version => $provider->{requires}{$_} }, $name ] }
            sort keys %{ $provider->{requires} };
    }
    my @ordered = ((grep { $_->{from} eq 'sibling' } @found), (grep { $_->{from} ne 'sibling' } @found));
    return (\@ordered, \@problems);
}

sub sentence {
    my ($dist, $problem) = @_;
    my $name   = $problem->{name};
    my $wanted = defined $problem->{wanted} && length $problem->{wanted} && $problem->{wanted} ne '0'
        ? " $problem->{wanted} or later" : '';
    my $have   = defined $problem->{have} ? " $problem->{have}" : '';
    if ($problem->{kind} eq 'missing') {
        my $asked = defined $problem->{for} ? " $problem->{for} asks for it." : '';
        return "$dist needs $name$wanted installed before it is configured, "
             . "or beside it as a sibling directory.$asked";
    }
    return "$dist needs $name$wanted, and found $name$have at $problem->{dir}."
        if $problem->{kind} eq 'old';
    return "$dist needs $problem->{header} from $name, and $name$have at $problem->{dir} does not have it.";
}

sub _quoted {
    my ($path) = @_;
    return $path =~ /\s/ ? qq{"$path"} : $path;
}

sub _stem {
    my ($name) = @_;
    my @parts = ('auto', split /::/, $name);
    return defined &DynaLoader::mod2fname ? DynaLoader::mod2fname(\@parts) : $parts[-1];
}

sub library {
    my ($provider, %given) = @_;
    my $os     = defined $given{os} ? $given{os} : $^O;
    my $config = $given{config} || {};
    return unless $provider->{link} && $LINKS_THE_LIBRARY{$os};
    my $name  = $provider->{name};
    my $stem  = _stem($name);
    my $dlext = defined $config->{dlext} ? $config->{dlext} : 'dll';
    my $a     = defined $config->{_a} ? $config->{_a} : '.a';
    my @names = $os eq 'MSWin32' ? ("lib$stem.dll.a", "$stem.lib", "$stem.$dlext", "$stem$a")
              : $os eq 'android' ? ("$stem.$dlext")
              :                    ("$stem.dll");
    my @auto = ('auto', split /::/, $name);
    my @dirs;
    push @dirs, File::Spec->catdir($provider->{root}, 'blib', 'arch', @auto)
        if defined $provider->{root};
    push @dirs, map { File::Spec->catdir($_, @auto) } grep { defined && !ref } @{ $given{inc} || \@INC };
    for my $dir (grep { -d $_ } @dirs) {
        for my $file (map { File::Spec->catfile($dir, $_) } @names) {
            return $file if -f $file;
        }
    }
    die "ExtUtils::Configure: on $os a consumer of $name links against its library, and none of "
      . "@names was found in: @dirs\n";
}

sub flags {
    my ($providers, %given) = @_;
    my $os = defined $given{os} ? $given{os} : $^O;
    my (%seen_dir, %seen_lib, @inc, @libs, @link);
    my $undefined = 0;
    for my $provider (@$providers) {
        push @inc, map { '-I' . _quoted($_) } grep { !$seen_dir{$_}++ } @{ $provider->{dirs} };
        push @libs, grep { !$seen_lib{$_}++ } split ' ', $provider->{libs};
        next unless $provider->{link};
        $undefined = 1 if $GNU_LD{$os};
        my $library = library($provider, %given);
        push @link, _quoted($library) if defined $library;
    }
    return (
        INC       => join(' ', @inc),
        LIBS      => join(' ', @libs),
        link      => \@link,
        undefined => $undefined,
    );
}

1;

__END__

=head1 NAME

ExtUtils::Configure::Provider - what a distribution gives to others, written and found

=head1 SYNOPSIS

    use ExtUtils::Configure::Provider;

    my $provider = ExtUtils::Configure::Provider::find('Shared::Arena');
    print "sa_abi.h is in $provider->{dir}\n" if $provider;

=head1 DESCRIPTION

Writes the record a provider installs beside its headers, and finds a
provider from a consumer: in a checkout beside it, by its installed record,
or by an C<Install/Files.pm> that L<ExtUtils::Depends> wrote. This is what
is behind C<provides> and C<uses> in L<ExtUtils::Configure>.

=head1 FUNCTIONS

=head2 find

    my $provider = ExtUtils::Configure::Provider::find($module, %options);

A hash with C<name>, C<version>, C<dir>, C<dirs>, C<headers>, C<requires>,
C<link>, C<libs> and C<from>, or nothing. C<inc> is a list of directories in
place of C<@INC>. C<sibling> and C<header> are as under C<uses>.
C<no_sibling> leaves checkouts out. C<from> is the directory to look for
checkouts from.

=head2 resolve

    my ($found, $problems) = ExtUtils::Configure::Provider::resolve(\@uses, %options);

Finds each entry and all that each requires. C<$found> is the providers,
each once, checkouts first. C<$problems> is a list of hashes, each with a
C<kind> of C<missing>, C<old> or C<header>.

=head2 sentence

    my $said = ExtUtils::Configure::Provider::sentence($dist, $problem);

A problem as one sentence.

=head2 flags

    my %flags = ExtUtils::Configure::Provider::flags($found, %options);

C<INC> and C<LIBS> for a consumer of those providers, C<link>, a list of
libraries to put after its objects, and C<undefined>, true where its link
allows names the provider defines when it is loaded. C<os> and C<config>
stand in for C<$^O> and C<%Config>.

=head2 library

    my $file = ExtUtils::Configure::Provider::library($provider, %options);

The library a consumer links against on Windows, Cygwin and Android, for a
provider whose record says C<link>. Nothing on other systems. Dies where one
is needed and none is found.

=head2 write_record

    ExtUtils::Configure::Provider::write_record($file,
        name => 'Some::Module', version => '0.01', headers => ['some_abi.h'],
        requires => { 'Other::Module' => '0.07' }, link => 0, libs => '');

Writes a record. C<libs> that hold a C<-L> or a C<-I> are refused.

=head2 read_record

    my $record = ExtUtils::Configure::Provider::read_record($file);

Reads one, as a hash with C<format>, C<name>, C<version>, C<headers>,
C<requires>, C<link> and C<libs>.

=head2 module_path

=head2 dist_name

C<Some::Module> as C<Some/Module> and as C<Some-Module>.


=head1 AUTHOR

LNATION <email@lnation.org>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
