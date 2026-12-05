package App::pperlbrew;
use strict;
use warnings;
use 5.008;
our $VERSION = '0.2612040';
use Config qw( %Config );

use Getopt::Long ();
use App::PPerlbrew::TempDir ();

use App::PPerlbrew::Util qw(
    absolute_path files_are_the_same uniq find_similar_tokens shell_quote prompt
    looks_like_url_of_skaji_relocatable_perl
    looks_like_sys_would_be_compatible_with_skaji_relocatable_perl
    make_skaji_relocatable_perl_url
);
use App::PPerlbrew::Path ();
use App::PPerlbrew::Path::Root ();
use App::PPerlbrew::HTTP qw( http_download http_get );
use App::PPerlbrew::Patchperl qw( maybe_patchperl );
use App::PPerlbrew::Sys;

### global variables

$ENV{SHELL} ||= '/bin/sh';

local $SIG{__DIE__} = sub {
    my $message = shift;
    warn $message;
    exit(1);
};

our $CONFIG;
our $PPERLBREW_ROOT;
our $PPERLBREW_HOME;

my @flavors = (
    {
        d_option => 'usethreads',
        implies  => 'multi',
        common   => 1,
        opt      => 'thread|threads'
    },    # threads is for backward compatibility

    {
        d_option => 'usemultiplicity',
        opt      => 'multi'
    },

    {
        d_option => 'uselongdouble',
        common   => 1,
        opt      => 'ld'
    },

    {
        d_option => 'use64bitint',
        common   => 1,
        opt      => '64int'
    },

    {
        d_option => 'use64bitall',
        implies  => '64int',
        opt      => '64all'
    },

    {
        d_option => 'DEBUGGING',
        opt      => 'debug'
    },

    {
        d_option => 'cc=clang',
        opt      => 'clang'
    },
);

my %flavor;
my $flavor_ix = 0;
for (@flavors) {
    my ($name) = $_->{opt} =~ /([^|]+)/;
    $_->{name}     = $name;
    $_->{ix}       = ++$flavor_ix;
    $flavor{$name} = $_;
}
for (@flavors) {
    if ( my $implies = $_->{implies} ) {
        $flavor{$implies}{implied_by} = $_->{name};
    }
}

my %command_aliases = (
    'rm' => 'uninstall',
    'delete' => 'uninstall',
);

sub resolve_command_alias {
    my $x = shift;
    $command_aliases{$x};
}

### methods
sub new {
    my ( $class, @argv ) = @_;

    my %opt = (
        original_argv => \@argv,
        args          => [],
        yes           => 0,
        force         => 0,
        quiet         => 0,
        D             => [],
        U             => [],
        A             => [],
        sitecustomize => '',
        destdir       => '',
        noman         => '',
        variation     => '',
        both          => [],
        append        => '',
        reverse       => 0,
        verbose       => 0,
    );

    $opt{$_} = '' for keys %flavor;

    if (@argv) {

        # build a local @ARGV to allow us to use an older
        # Getopt::Long API in case we are building on an older system
        local (@ARGV) = @argv;

        Getopt::Long::Configure(
            'pass_through',
            'no_ignore_case',
            'bundling',
            'permute',    # default behaviour except 'exec'
        );

        $class->parse_cmdline( \%opt );

        $opt{args} = \@ARGV;

        # fix up the effect of 'bundling'
        foreach my $flags ( @opt{qw(D U A)} ) {
            foreach my $value ( @{$flags} ) {
                $value =~ s/^=//;
            }
        }
    }

    # A bootstrap collision requires an explicit --force. Most other commands
    # historically treat --yes as equivalent when args() prepares dispatch.
    $opt{explicit_force} = $opt{force};
    my $self = bless \%opt, $class;

    # Treat --root option same way as env variable PPERLBREW_ROOT (with higher priority)
    if ( $opt{root} ) {
        $ENV{PPERLBREW_ROOT} = $self->root( $opt{root} );
    }

    if ( $opt{builddir} ) {
        $self->{builddir} = App::PPerlbrew::Path->new( $opt{builddir} );
    }

    # Ensure propagation of $PPERLBREW_HOME and $PPERLBREW_ROOT
    $self->root;
    $self->home;

    if ( $self->{verbose} ) {
        $App::PPerlbrew::HTTP::HTTP_VERBOSE = 1;
    }

    return $self;
}

sub parse_cmdline {
    my ( $self, $params, @ext ) = @_;

    my @f = map { $flavor{$_}{opt} || $_ } keys %flavor;

    return Getopt::Long::GetOptions(
        $params,

        'yes',
        'force|f',
        'reverse',
        'notest|n',
        'quiet|q',
        'verbose|v',
        'input|i=s',
        'output|o=s',
        'as=s',
        'from=s',
        'append=s',
        'help|h',
        'version',
        'root=s',
        'switch',
        'all',
        'shell=s',
        'no-patchperl',
        'no-decoration',

        "builddir=s",

        # options passed directly to Configure
        'D=s@',
        'U=s@',
        'A=s@',

        'j=i',

        # options that affect Configure and customize post-build
        'sitecustomize=s',
        'destdir=s',
        'noman',

        # flavors support
        'both|b=s@',
        'all-variations',
        'common-variations',
        @f,

        @ext
    );
}

sub sys { App::PPerlbrew::Sys:: }

sub root {
    my ( $self, $new_root ) = @_;

    $new_root ||=
           $PPERLBREW_ROOT
        || $ENV{PPERLBREW_ROOT}
        || App::PPerlbrew::Path->new( $ENV{HOME}, "perl5", "pperlbrew" )->stringify
        unless $self->{root};

    $self->{root} = $PPERLBREW_ROOT = $new_root
        if defined $new_root;

    $self->{root} = App::PPerlbrew::Path::Root->new( $self->{root} )
        unless ref $self->{root};

    $self->{root} = App::PPerlbrew::Path::Root->new( $self->{root}->stringify )
        unless $self->{root}->isa('App::PPerlbrew::Path::Root');

    return $self->{root};
}

sub home {
    my ( $self, $new_home ) = @_;

    $new_home ||=
           $PPERLBREW_HOME
        || $ENV{PPERLBREW_HOME}
        || App::PPerlbrew::Path->new( $ENV{HOME}, ".pperlbrew" )->stringify
        unless $self->{home};

    $self->{home} = $PPERLBREW_HOME = $new_home
        if defined $new_home;

    $self->{home} = App::PPerlbrew::Path->new( $self->{home} )
        unless ref $self->{home};

    return $self->{home};
}

sub builddir {
    my ($self) = @_;

    return $self->{builddir} || $self->root->build;
}

sub current_perl {
    my ( $self, $v ) = @_;
    $self->{current_perl} = $v if $v;
    return $self->{current_perl} || $self->env('PPERLBREW_PERL') || '';
}

sub current_lib {
    my ( $self, $v ) = @_;
    $self->{current_lib} = $v if $v;
    return $self->{current_lib} || $self->env('PPERLBREW_LIB') || '';
}

sub current_shell_is_bashish {
    my ($self) = @_;
    return ( $self->current_shell eq 'bash' ) || ( $self->current_shell eq 'zsh' );
}

sub current_shell {
    my ( $self, $x ) = @_;
    $self->{current_shell} = $x if $x;
    return $self->{current_shell} ||= do {
        my $shell_name = App::PPerlbrew::Path->new( $self->{shell} || $self->env('SHELL') )->basename;
        $shell_name =~ s/\d+$//;
        $shell_name;
    };
}

sub current_env {
    my ($self) = @_;
    my $l = $self->current_lib;
    $l = "@" . $l if $l;
    return $self->current_perl . $l;
}

sub installed_perl_executable {
    my ( $self, $name ) = @_;
    die unless $name;

    my $executable = $self->root->perls($name)->perl;
    return $executable if -e $executable;
    return "";
}

sub configure_args {
    my ( $self, $name ) = @_;

    my $perl_cmd = $self->installed_perl_executable($name);
    my $code     = 'while(($_,$v)=each(%Config)){print"$_ $v" if /config_arg/}';

    my @output = split "\n" => $self->do_capture( $perl_cmd, '-MConfig', '-wle', $code );

    my %arg;
    for (@output) {
        my ( $k, $v ) = split " ", $_, 2;
        $arg{$k} = $v;
    }

    if (wantarray) {
        return map { $arg{"config_arg$_"} } ( 1 .. $arg{config_argc} );
    }

    return $arg{config_args};
}

sub cpan_mirror {
    my ( $self, $v ) = @_;

    $self->{cpan_mirror} = $v if $v;

    unless ( $self->{cpan_mirror} ) {
        $self->{cpan_mirror} = $self->env("PPERLBREW_CPAN_MIRROR") || "https://cpan.metacpan.org";
        $self->{cpan_mirror} =~ s{/+$}{};
    }

    return $self->{cpan_mirror};
}

sub env {
    my ( $self, $name ) = @_;
    return $ENV{$name} if $name;
    return \%ENV;
}

sub is_shell_csh {
    my ($self) = @_;
    return 1 if $self->env('SHELL') =~ /(t?csh)/;
    return 0;
}

# Entry point method: handles all the arguments
# and dispatches to an appropriate internal
# method to execute the corresponding command.
# Check the upstream manager without running it or sourcing its saved selection.
# A packaged executable can live on PATH while its initialized root lives elsewhere.
sub perlbrew_is_present {
    return 1 if grep { defined $_ && length $_ }
        @ENV{qw(PERLBREW_SHELLRC_VERSION PERLBREW_PERL PERLBREW_PATH)};

    my @roots;
    push @roots, $ENV{PERLBREW_ROOT} if $ENV{PERLBREW_ROOT};
    push @roots, "$ENV{HOME}/perl5/perlbrew" if $ENV{HOME};
    for my $root (@roots) {
        return 1 if -f "$root/etc/perlbrew-completion.bash";
    }

    my @dirs = (map { "$_/bin" } @roots);
    push @dirs, split /:/, $ENV{PATH}, -1 if defined $ENV{PATH};
    for my $dir (@dirs) {
        my $program = (length($dir) ? $dir : '.') . '/perlbrew';
        return 1 if -f $program && -x $program;
    }
    return 0;
}

# Both launchers enter here. Shell functions do some commands themselves and
# can need several environment queries for one switch. Keep those internal
# reads quiet without exporting a flag that a later command might inherit.
sub run_cli {
    my ($class, $cpan_executable, @argv) = @_;
    my $shell_helper = @argv && $argv[0] eq '--shell-helper';
    shift @argv if $shell_helper;

    if (!$shell_helper || (@argv && $argv[0] eq 'check')) {
        if (perlbrew_is_present()) {
            print STDERR "pperlbrew: warning: perlbrew detected. Both managers can change PATH and the default Perl for future shells. Use pperlbrew as your sole Perl manager, including for Perl 5.\n";
        }
        return if $shell_helper;
    }
    elsif (!@argv || $argv[0] !~ /\A(?:env|display-pristine-path|help|list|compgen)\z/) {
        die "Unknown pperlbrew shell helper\n";
    }

    my $app = $class->new(@argv);
    $app->{cpan_executable} = $cpan_executable if defined $cpan_executable;
    $app->run;
}

sub run {
    my ($self) = @_;
    $self->run_command( $self->args );
}

sub args {
    my ($self) = @_;

    # keep 'force' and 'yes' coherent across commands
    $self->{force} = $self->{yes} = 1 if ( $self->{force} || $self->{yes} );

    return @{ $self->{args} };
}

sub commands {
    my ($self) = @_;

    my $package = ref $self ? ref $self : $self;

    my @commands;
    my $symtable = do {
        # Inspect the dispatch class itself so subclasses can add commands
        # without maintaining a second registry for completion.
        no strict 'refs';
        \%{ $package . '::' };
    };

    foreach my $sym ( keys %$symtable ) {
        if ( $sym =~ /^run_command_/ ) {
            my $glob = $symtable->{$sym};
            if ( ref($glob) eq 'CODE' || defined *$glob{CODE} ) {

                # with perl >= 5.27 stash entry can points to a CV directly
                $sym =~ s/^run_command_//;
                $sym =~ s/_/-/g;
                push @commands, $sym;
            }
        }
    }

    return @commands;
}

sub find_similar_commands {
    my ( $self, $command ) = @_;

    $command =~ s/_/-/g;

    return @{ find_similar_tokens($command, [ sort $self->commands ]) };
}

# The CLI uses hyphens; method names use underscores. Resolve aliases after
# direct lookup so the same command table drives dispatch and completion.
sub run_command {
    my ( $self, $x, @args ) = @_;
    my $command = $x;

    if ( $self->{version} ) {
        $x = 'version';
    }
    elsif ( !$x ) {
        $x    = 'help';
        @args = ( 0, 0 );
    }
    elsif ( $x eq 'help' ) {
        @args = ( 0, 2 ) unless @args;
    }

    my $s = $self->can("run_command_$x");
    unless ($s) {
        $x =~ y/-/_/;
        $s = $self->can("run_command_$x");
    }

    unless ($s) {
        if (my $x = resolve_command_alias($x)) {
            $s = $self->can("run_command_$x")
        }
    }

    unless ($s) {
        my @commands = $self->find_similar_commands($x);

        if ( @commands > 1 ) {
            @commands = map { '    ' . $_ } @commands;
            die "Unknown command: `$command`. Did you mean one of the following?\n" . join( "\n", @commands ) . "\n";
        }
        elsif ( @commands == 1 ) {
            die "Unknown command: `$command`. Did you mean `$commands[0]`?\n";
        }
        else {
            die "Unknown command: `$command`. Typo?\n";
        }
    }

    $self->$s(@args);
}

sub run_command_version {
    my ($self)  = @_;
    my $package = ref $self;
    my $version = $self->VERSION;
    print "pperlbrew  - $package/$version\n";
}

# Read the same manual in both installation modes. A bootstrap release
# renders the POD at packaging time; a CPAN install can render it locally.
sub run_command_help {
    my ($self, $command, $verbose, $return_text) = @_;
    my $manual = "$App::PPerlbrew::Util::SHARE_DIR/manual.txt";
    my $text;
    if (-f $manual) {
        open my $fh, '<', $manual or die "Cannot open $manual: $!";
        local $/;
        $text = <$fh>;
    } else {
        require Pod::Text;
        my $parser = Pod::Text->new;
        $parser->output_string(\$text);
        $parser->parse_file($0);
    }
    if ($command && !defined $verbose) {
        my $method = $self->can("run_command_help_$command");
        return $self->$method() if $method;
        $command = resolve_command_alias($command) || $command;
        my $heading = 'COMMAND: ' . uc($command);
        my ($section) = $text =~ /^\Q$heading\E\n(.*?)(?=^\S|\z)/ms;
        $section = "Cannot find documentation for '$command'\n\n" unless defined $section;
        $section =~ s/^    //gm;
        return "\n$section" if $return_text;
        print "\n$section";
        return;
    }
    unless ($verbose) {
        my ($synopsis) = $text =~ /^SYNOPSIS\n(.*?)(?=^\S|\z)/ms;
        $text = "Usage:\n$synopsis";
    }
    my $status = defined $command ? $command : 1;
    my $output = $status ? \*STDERR : \*STDOUT;
    print {$output} $text;
    exit $status;
}

# introspection for compgen
my %comp_installed = (
    use    => 1,
    switch => 1,
);

sub run_command_compgen {
    my ( $self, $cur, @args ) = @_;

    $cur = 0 unless defined($cur);

    # do `tail -f bashcomp.log` for debugging
    if ( $self->env('PPERLBREW_DEBUG_COMPLETION') ) {
        open my $log, '>>', 'bashcomp.log';
        print $log "[$$] $cur of [@args]\n";
    }
    my $subcommand           = $args[1];
    my $subcommand_completed = ( $cur >= 2 );

    if ( !$subcommand_completed ) {
        $self->_compgen( $subcommand, $self->commands );
    }
    else {    # complete args of a subcommand
        if ( $comp_installed{$subcommand} ) {
            if ( $cur <= 2 ) {
                my $part;
                if ( defined( $part = $args[2] ) ) {
                    $part = qr/ \Q$part\E /xms;
                }
                $self->_compgen( $part, map { $_->{name} } $self->installed_perls() );
            }
        }
        elsif ( $subcommand eq 'help' ) {
            if ( $cur <= 2 ) {
                $self->_compgen( $args[2], $self->commands() );
            }
        }
    }
}

sub _compgen {
    my ( $self, $part, @reply ) = @_;
    if ( defined $part ) {
        $part  = qr/\A \Q$part\E /xms if ref($part) ne ref(qr//);
        @reply = grep { /$part/ } @reply;
    }
    foreach my $word (@reply) {
        print $word, "\n";
    }
}

# Internal utility function.
# Given a specific perl version, e.g., perl-5.27.4
# returns a string with a formatted version number such
# as 05027004. Such string can be used as a number
# in order to make either a string comparison
# or a numeric comparison.
#
# In the case of cperl the major number is added by 6
# so that it would match the project claim of being
# Perl 5+6 = 11. The final result is then
# multiplied by a negative factor (-1) in order
# to make cperl being "less" in the ordered list
# than a normal Perl installation.
#
# The returned string is made by four pieces of two digits each:
# MMmmppbb
# where:
# MM is the major Perl version (e.g., 5 -> 05)
# mm is the minor Perl version (e.g. 27 -> 27)
# pp is the patch level (e.g., 4 -> 04)
# bb is the blead flag: it is 00 for a "normal" release, or 01 for a blead one
sub comparable_perl_version {
    my ( $self, $perl_version )   = @_;
    my ( $is_cperl, $is_blead )   = ( 0, 0 );
    my ( $major, $minor, $patch ) = ( 0, 0, 0 );
    if ( $perl_version =~ /^(?:[pj]perl-)?(?:(c?perl)-?)?(\d)\.(\d+).(\d+).*/ ) {
        $is_cperl = $1 && ( $1 eq 'cperl' );
        $major    = $2 + ( $is_cperl ? 6 : 0 );    # major version
        $minor    = $3;                            # minor version
        $patch    = $4;                            # patch level

    }
    elsif ( $perl_version =~ /^(?:(c?perl)-?)?-?(blead)$/ ) {

        # in the case of a blead release use a fake high number
        # to assume it is the "latest" release number available
        $is_cperl = $1 && ( $1 eq 'cperl' );
        $is_blead = $2 && ( $2 eq 'blead' );
        ( $major, $minor, $patch ) = ( 5, 99, 99 );
    }

    return ( $is_cperl ? -1 : 1 ) * sprintf(
        '%02d%02d%02d%02d',
        $major + ( $is_cperl ? 6 : 0 ),    # major version
        $minor,                            # minor version
        $patch,                            # patch level
        $is_blead
    );                                     # blead
}

# Internal method.
# Performs a comparable sort of the perl versions specified as
# list.
sub sort_perl_versions {
    my ( $self, @perls ) = @_;

    return map { $_->[0] }
        sort   { ( $self->{reverse} ? $a->[1] <=> $b->[1] : $b->[1] <=> $a->[1] ) }
        map    { [$_, $self->comparable_perl_version($_)] } @perls;
}

sub run_command_available {
    my ($self, $family) = @_;
    die "Usage: pperlbrew available [perl|pperl|jperl]\n" if defined $family && $family !~ /\A(?:perl|pperl|jperl)\z/;

    my @installed  = $self->installed_perls(@_);
    my $is_verbose = $self->{verbose};

    my @sections = ( ['pperl', 'runtime_distributions'], ['jperl', 'runtime_distributions'], ['perl', 'available_perl_distributions'] );

    for (@sections) {
        my ( $header, $method ) = @$_;

        next if defined $family && $family ne $header;
        print "# $header\n";

        my $perls = $self->$method($header);

        # sort the keys of Perl installation (Randal to the rescue!)
        my @sorted_perls = $self->sort_perl_versions( sort keys %$perls );

        for my $available (@sorted_perls) {
            my $url = $perls->{$available};
            my $ctime;

            for my $installed (@installed) {
                my $name = $installed->{name};
                my $cur  = $installed->{is_current};
                if ( $available eq $installed->{name} ) {
                    $ctime = $installed->{ctime};
                    last;
                }
            }

            printf "%1s %12s  %s %s\n", $ctime ? 'i' : '', $available,
                (
                  $is_verbose
                ? $ctime
                        ? "INSTALLED on $ctime via"
                        : 'available from '
                : ''
                ),
                ( $is_verbose ? "<$url>" : '' );
        }
        print "\n\n";
    }

    return;
}

sub runtime_distributions {
    my ($self, $family) = @_;
    require App::PPerlbrew::Runtime;
    my $all = App::PPerlbrew::Runtime::catalog();
    return { map { $_ => $all->{$_}{url} } grep { /^\Q$family\E-/ } keys %$all };
}

sub available_perls {
    my ($self) = @_;
    my %dists = ( %{ $self->available_perl_distributions } );
    return $self->sort_perl_versions( keys %dists );
}

# -> Map[ NameVersion =>  URL ]
sub available_perl_distributions {
    my ($self) = @_;
    my $perls = {};
    my @perllist;

    # we got impatient waiting for cpan.org to get updated to show 5.28...
    # So, we also fetch from metacpan for anything that looks perlish,
    # and we do our own processing to filter out the development
    # releases and minor versions when needed (using
    # filter_perl_available)
    my $json = http_get('https://fastapi.metacpan.org/v1/release/versions/perl')
        or die "\nERROR: Unable to retrieve list of perls from Metacpan.\n\n";

    require App::PPerlbrew::ReleaseJSON;
    my $decoded = App::PPerlbrew::ReleaseJSON::decode($json);
    for my $release ( @{ $decoded->{releases} } ) {
        next
            if !$release->{authorized};
        push @perllist, [$release->{name}, $release->{download_url}];
    }
    foreach my $perl ( $self->filter_perl_available( \@perllist ) ) {
        $perls->{ $perl->[0] } = $perl->[1];
    }

    return $perls;
}

# $perllist is an arrayref of arrayrefs.  The inner arrayrefs are of the
# format: [ <perl_name>, <perl_url> ]
#   perl_name = something like perl-5.28.0
#   perl_url  = URL the Perl is available from.
#
# If $self->{all} is true, this just returns a list of the contents of
# the list referenced by $perllist
#
# Otherwise, this looks for even middle numbers in the version and no
# suffix (like -RC1) following the URL, and returns the list of
# arrayrefs that so match
#
# If any "newest" Perl has a
sub filter_perl_available {
    my ( $self, $perllist ) = @_;

    if ( $self->{all} ) { return @$perllist; }

    my %max_release;
    foreach my $perl (@$perllist) {
        my $ver = $perl->[0];
        if ( $ver !~ m/^perl-5\.[0-9]*[02468]\.[0-9]+$/ ) { next; }    # most likely TRIAL or RC, or a DEV release

        my ( $release_line, $minor ) = $ver =~ m/^perl-5\.([0-9]+)\.([0-9]+)/;
        if ( exists $max_release{$release_line} ) {
            if ( $max_release{$release_line}->[0] > $minor ) { next; }    # We have a newer release
        }

        $max_release{$release_line} = [$minor, $perl];
    }

    return map { $_->[1] } values %max_release;
}

sub perl_release {
    my ( $self, $version ) = @_;
    my $mirror = $self->cpan_mirror();

    # try CPAN::Perl::Releases
    require CPAN::Perl::Releases;
    my $tarballs = CPAN::Perl::Releases::perl_tarballs($version);

    my $x = ( values %$tarballs )[0];
    if ($x) {
        my $dist_tarball     = ( split( "/", $x ) )[-1];
        my $dist_tarball_url = "$mirror/authors/id/$x";
        return ( $dist_tarball, $dist_tarball_url );
    }

    # try src/5.0 symlinks, either perl-5.X or perl5.X; favor .tar.bz2 over .tar.gz
    my $index = http_get("https://cpan.metacpan.org/src/5.0/");
    if ($index) {
        for my $prefix ( "perl-", "perl" ) {
            for my $suffix ( ".tar.bz2", ".tar.gz" ) {
                my $dist_tarball     = "$prefix$version$suffix";
                my $dist_tarball_url = "$mirror/src/5.0/$dist_tarball";
                return ( $dist_tarball, $dist_tarball_url )
                    if ( $index =~ /href\s*=\s*"\Q$dist_tarball\E"/ms );
            }
        }
    }

    my $json = http_get("https://fastapi.metacpan.org/v1/release/_search?size=1&q=name:perl-${version}");

    my $result;
    require App::PPerlbrew::ReleaseJSON;
    unless ( $json and $result = App::PPerlbrew::ReleaseJSON::decode($json)->{hits}{hits}[0] ) {
        die "ERROR: Failed to locate perl-${version} tarball.";
    }

    my ( $dist_path, $dist_tarball ) =
        $result->{_source}{download_url} =~ m[(/authors/id/.+/(perl-${version}.tar.(gz|bz2|xz)))$];
    die "ERROR: Cannot find the tarball for perl-$version\n"
        if !$dist_path and !$dist_tarball;
    my $dist_tarball_url = "https://cpan.metacpan.org${dist_path}";
    return ( $dist_tarball, $dist_tarball_url );
}

sub release_detail_perl_local {
    my ( $self, $dist, $rd ) = @_;
    $rd ||= {};
    my $error    = 1;
    my $mirror   = $self->cpan_mirror();
    require CPAN::Perl::Releases;
    my $tarballs = CPAN::Perl::Releases::perl_tarballs( $rd->{version} );
    if ( keys %$tarballs ) {
        for ( "tar.bz2", "tar.gz" ) {
            if ( my $x = $tarballs->{$_} ) {
                $rd->{tarball_name} = ( split( "/", $x ) )[-1];
                $rd->{tarball_url}  = "$mirror/authors/id/$x";
                $error              = 0;
                last;
            }
        }
    }
    return ( $error, $rd );
}

sub release_detail_perl_remote {
    my ( $self, $dist, $rd ) = @_;
    $rd ||= {};
    my $error  = 1;
    my $mirror = $self->cpan_mirror();

    my $version = $rd->{version};

    # try src/5.0 symlinks, either perl-5.X or perl5.X; favor .tar.bz2 over .tar.gz
    my $index = http_get("https://cpan.metacpan.org/src/5.0/");
    if ($index) {
        for my $prefix ( "perl-", "perl" ) {
            for my $suffix ( ".tar.bz2", ".tar.gz" ) {
                my $dist_tarball     = "$prefix$version$suffix";
                my $dist_tarball_url = "$mirror/src/5.0/$dist_tarball";
                if ( $index =~ /href\s*=\s*"\Q$dist_tarball\E"/ms ) {
                    $rd->{tarball_url}  = $dist_tarball_url;
                    $rd->{tarball_name} = $dist_tarball;
                    $error              = 0;
                    return ( $error, $rd );
                }
            }
        }
    }

    my $json = http_get("https://fastapi.metacpan.org/v1/release/_search?size=1&q=name:perl-${version}");

    my $result;
    require App::PPerlbrew::ReleaseJSON;
    unless ( $json and $result = App::PPerlbrew::ReleaseJSON::decode($json)->{hits}{hits}[0] ) {
        die "ERROR: Failed to locate perl-${version} tarball.";
    }

    my ( $dist_path, $dist_tarball ) =
        $result->{_source}{download_url} =~ m[(/authors/id/.+/(perl-${version}.tar.(gz|bz2|xz)))$];
    die "ERROR: Cannot find the tarball for perl-$version\n"
        if !$dist_path and !$dist_tarball;
    my $dist_tarball_url = "https://cpan.metacpan.org${dist_path}";

    $rd->{tarball_name} = $dist_tarball;
    $rd->{tarball_url}  = $dist_tarball_url;
    $error              = 0;

    return ( $error, $rd );
}

sub release_detail {
    my ( $self, $dist ) = @_;
    my ( $dist_type, $dist_version );

    ( $dist_type, $dist_version ) = $dist =~ /^ (?: (perl) -? )? ( [\d._]+ (?:-RC\d+)? |git|stable|blead)$/x;
    $dist_type = "perl" if $dist_version && !$dist_type;

    my $rd = {
        type         => $dist_type,
        version      => $dist_version,
        tarball_url  => undef,
        tarball_name => undef,
    };

    # dynamic methods: release_detail_perl_local, release_detail_perl_remote
    my $m_local  = "release_detail_${dist_type}_local";
    my $m_remote = "release_detail_${dist_type}_remote";

    unless ($self->can($m_local) && $self->can($m_remote)) {
        die "ERROR: Unknown dist type: $dist_type\n";
    }

    my ($error) = $self->$m_local( $dist, $rd );
    ($error) = $self->$m_remote( $dist, $rd ) if $error;

    if ($error) {
        die "ERROR: Fail to get the tarball URL for dist: $dist\n";
    }

    return $rd;
}

sub run_command_init {
    my $self = shift;
    my @args = @_;

    if ( @args && $args[0] eq '-' ) {
        if ( $self->current_shell_is_bashish ) {
            $self->run_command_init_in_bash;
        }
        exit 0;
    }

    $_->mkpath for ( grep { !-d $_ } map { $self->root->$_ } qw(perls dists build etc bin) );

    if ($self->{cpan_executable}) {
        my $link = $self->root->bin("pperlbrew")->stringify;
        unless (-e $link || -l $link) {
            symlink($self->{cpan_executable}, $link) or -e $link
                or die "Cannot link the CPAN executable at $link: $!";
        }
    }

    my $etc_dir = $self->root->etc;

    for (
        ["bashrc",                   "BASHRC_CONTENT"],
        ["cshrc",                    "CSHRC_CONTENT"],
        ["csh_reinit",               "CSH_REINIT_CONTENT"],
        ["csh_wrapper",              "CSH_WRAPPER_CONTENT"],
        ["csh_set_path",             "CSH_SET_PATH_CONTENT"],
        ["pperlbrew-completion.bash", "BASH_COMPLETION_CONTENT"],
        ["pperlbrew.fish",            "PPERLBREW_FISH_CONTENT"],
        )
    {
        my ( $file_name, $method ) = @$_;
        App::PPerlbrew::TempDir->write_atomic($etc_dir, $file_name, scalar $self->$method, 0644);

    }

    my $root_dir = $self->root->stringify_with_tilde;

    # Activated shells already load the integration files. Other users need
    # a startup line in the syntax of their login shell.
    if ( $ENV{PPERLBREW_SHELLRC_VERSION} ) {
        print("\npperlbrew root ($root_dir) is initialized.\n");
    }
    else {
        my $shell = $self->current_shell;
        my ($rc, $yourshrc, $source) = ('bashrc', '.profile', '.');
        if ($shell =~ /^(t?csh)$/) {
            ($rc, $yourshrc, $source) = ('cshrc', ".$1" . 'rc', 'source');
        } elsif ($shell eq 'fish') {
            ($rc, $yourshrc, $source) = ('pperlbrew.fish', '.config/fish/config.fish', 'source');
        } elsif ($shell eq 'bash') {
            $yourshrc = '.bashrc';
        } elsif ($shell =~ /^zsh/) {
            $yourshrc = '.zshrc';
        }

        my $quote = sub {
            my $path = shift;
            $path =~ s/\\/\\\\/g if $shell eq 'fish';
            $path =~ s/'/'\\''/g;
            return "'$path'";
        };
        my @lines;
        for my $var (qw(PPERLBREW_ROOT PPERLBREW_HOME)) {
            my $is_root = $var eq 'PPERLBREW_ROOT';
            my $path = $is_root ? $self->root : $self->home;
            my $default = $is_root ? 'perl5/pperlbrew' : '.pperlbrew';
            next if "$path" eq $self->env('HOME') . "/$default";
            my $value = $quote->("$path");
            push @lines, $shell eq 'fish' ? "set -gx $var $value"
                       : $shell =~ /csh$/ ? "setenv $var $value" : "export $var=$value";
        }
        push @lines, "$source " . $quote->("" . $self->root->etc->child($rc));
        my $code = join("\n    ", @lines);

        print <<INSTRUCTION;

pperlbrew root ($root_dir) is initialized.

Append the following piece of code to the end of your ~/${yourshrc} and start a
new shell, pperlbrew should be up and fully functional from there:

    $code

Simply run `pperlbrew` for usage details.

Happy brewing!

INSTRUCTION
    }

}

sub run_command_init_in_bash {
    print $_[0]->BASHRC_CONTENT;
}

sub run_command_self_install {
    my $self = shift;

    return $self->run_command_init if $self->{cpan_executable};
    $self->run_command_self_upgrade;
}

sub do_install_git {
    my ( $self, $dist ) = @_;
    my $dist_name;
    my $dist_git_describe;
    my $dist_version;

    opendir my $cwd_orig, ".";

    chdir $dist;

    if ( `git describe` =~ /v((5\.\d+\.\d+(?:-RC\d)?)(-\d+-\w+)?)$/ ) {
        $dist_name         = 'perl';
        $dist_git_describe = "v$1";
        $dist_version      = $2;
    }

    chdir $cwd_orig;

    unless ( $dist_version ) {
        die "Unable to determine Perl version from 'git describe'. "
          . "Please use --as to specify an installation name.\n"
          unless $self->{as};
        $dist_name    = 'perl';
        $dist_version = 'git';
    }

    my $dist_extracted_dir = absolute_path($dist) or die "Cannot locate $dist\n";
    $self->do_install_this( App::PPerlbrew::Path->new($dist_extracted_dir), $dist_version, "$dist_name-$dist_version" );
    return;
}

sub do_install_url {
    my ( $self, $dist ) = @_;
    my $dist_name = 'perl';

    # need the period to account for the file extension
    my ($dist_version) = $dist =~ m/-([\d.]+(?:-RC\d+)?|git)\./;
    my ($dist_tarball) = $dist =~ m{/([^/]*)$};

    if ( !$dist_version && $dist =~ /blead\.tar.gz$/ ) {
        $dist_version = "blead";
    }

    my $dist_tarball_path = $self->root->dists($dist_tarball);
    my $dist_tarball_url  = $dist;
    $dist = "$dist_name-$dist_version";    # we install it as this name later

    if ( $dist_tarball_url =~ m/^file/ ) {
        print "Installing $dist from local archive $dist_tarball_url\n";
        $dist_tarball_url =~ s/^file:\/+/\//;
        $dist_tarball_path = $dist_tarball_url;
    }
    else {
        print "Fetching $dist as $dist_tarball_path\n";
        my $error = http_download( $dist_tarball_url, $dist_tarball_path );
        die "ERROR: Failed to download $dist_tarball_url\n$error\n" if $error;
    }

    my $dist_extracted_path = $self->do_extract_tarball($dist_tarball_path);
    $self->do_install_this( $dist_extracted_path, $dist_version, $dist );
    return;
}

sub do_extract_tarball {
    my ( $self, $dist_tarball ) = @_;

    # This directory is emptied before extraction. Both the derived name and
    # an explicit --as must identify one child of the configured build root.
    my $dist_tarball_basename = $dist_tarball->basename(qr/\.tar\.(?:gz|bz2|xz)$/);
    my $build_name = $self->{as} || $dist_tarball_basename;
    validate_installation_name($build_name);
    my $workdir = $self->builddir->child($build_name);
    $workdir->rmpath;
    $workdir->mkpath;
    return extract_tarball_into($dist_tarball, $workdir);
}

sub extract_tarball_into {
    my ($archive, $directory) = @_;
    my $tar = $^O =~ /solaris|aix/ ? 'gtar' : 'tar';
    # Cygwin tar otherwise interprets a drive letter as a remote hostname.
    my @options = $^O eq 'cygwin' ? ('--force-local') : ();
    my $format = '-xzf';
    $format = '-xJf' if $archive =~ /\.xz\z/;
    $format = '-xjf' if $archive =~ /\.bz2\z/;
    system($tar, @options, $format, "$archive", '-C', "$directory") == 0
        or die "Failed to extract $archive into $directory\n";

    # Both CPAN source archives and relocatable distributions wrap their
    # installation tree in one directory. Its name can differ from the URL.
    my @entries = $directory->children;
    die "Expected one extracted directory under $directory\n"
        unless @entries == 1 && -d $entries[0];
    return $entries[0];
}

sub do_install_blead {
    my ($self) = @_;

    # We always blindly overwrite anything that's already there,
    # because blead is a moving target.
    my $dist_tarball_path = $self->root->dists("blead.tar.gz");
    unlink($dist_tarball_path) if -f $dist_tarball_path;

    $self->do_install_url("https://github.com/Perl/perl5/archive/blead.tar.gz");
}

sub resolve_stable_version {
    my ($self) = @_;

    my ( $latest_ver, $latest_minor );
    for my $cand ( $self->available_perls ) {
        my ( $ver, $minor ) = $cand =~ m/^perl-(5\.(6|8|[0-9]+[02468])\.[0-9]+)$/
            or next;
        ( $latest_ver, $latest_minor ) = ( $ver, $minor )
            if !defined $latest_minor
            || $latest_minor < $minor;
    }

    die "Can't determine latest stable Perl release\n"
        if !defined $latest_ver;

    return $latest_ver;
}

sub do_install_release {
    my ( $self, $dist, $dist_version ) = @_;

    my $rd        = $self->release_detail($dist);
    my $dist_type = $rd->{type};

    die "\"$dist\" does not look like a perl distribution name. " unless $dist_type && $dist_version =~ /^\d\./;

    my $dist_tarball      = $rd->{tarball_name};
    my $dist_tarball_url  = $rd->{tarball_url};
    my $dist_tarball_path = $self->root->dists($dist_tarball);

    if ( -f $dist_tarball_path ) {
        print "Using the previously fetched ${dist_tarball}\n"
            if $self->{verbose};
    }
    else {
        print "Fetching perl $dist_version as $dist_tarball_path\n" unless $self->{quiet};
        $self->run_command_download($dist);
    }

    my $dist_extracted_path = $self->do_extract_tarball($dist_tarball_path);
    $self->do_install_this( $dist_extracted_path, $dist_version, $dist );
    return;
}

sub validate_installation_name {
    my ($name) = @_;
    die "Invalid installation name '$name'.\n"
        if !length($name) || $name eq '.' || $name eq '..' || $name =~ m{[/\x00]};
}

sub run_command_install {
    my ( $self, $dist, $opts ) = @_;

    unless ( $self->root->exists ) {
        die( "ERROR: pperlbrew root " . $self->root . " does not exist. Run `pperlbrew init` to prepare it first.\n" );
    }

    unless ($dist) {
        $self->run_command_help("install");
        exit(-1);
    }

    validate_installation_name($self->{as}) if defined $self->{as};
    # A suffix is attached to a valid basename; validate the combined shape.
    validate_installation_name("perl$self->{append}") if length $self->{append};

    if ($dist =~ /^(?:pperl|jperl)(?:-|$)/ && !-f $dist) {
        require App::PPerlbrew::Runtime;
        die "--from expects a local pperl binary.\n" if $self->{from} && $dist !~ /^pperl-/;
        my @perl_flags = (grep { $self->{$_} } keys %flavor);
        push @perl_flags, grep { @{ $self->{$_} } } qw(D U A);
        die "Perl 5 build option(s) do not apply to $dist: " . join(', ', sort @perl_flags) . "\n"
            if @perl_flags;
        return App::PPerlbrew::Runtime::install($self, $dist);
    }
    die "--from expects a pperl-VERSION target.\n" if $self->{from};

    if ( my $url = make_skaji_relocatable_perl_url($dist, $self->sys) ) {
        return $self->run_command_install($url);
    }

    if ( my $detail = looks_like_url_of_skaji_relocatable_perl($dist) ) {
        if (looks_like_sys_would_be_compatible_with_skaji_relocatable_perl($detail, $self->sys)) {
            return $self->do_install_skaji_relocatable_perl($detail);
        } else {
            die "ERROR: The given url points to a tarball for different os/arch.\n";
        }
    }

    $self->{dist_name} = $dist;    # for help msg generation, set to non
                                   # normalized name

    my ( $dist_type, $dist_version );
    if ( ( $dist_type, $dist_version ) = $dist =~ /^(?:(c?perl)-?)?([\d._]+(?:-RC\d+)?|git|stable|blead)$/ ) {
        $dist_version = $self->resolve_stable_version if $dist_version eq 'stable';
        $dist_type ||= "perl";
        $dist = "${dist_type}-${dist_version}";    # normalize dist name

        my $installation_name = ( $self->{as} || $dist ) . $self->{variation} . $self->{append};
        if ( not $self->{force} and $self->is_installed($installation_name) ) {
            die "\nABORT: $installation_name is already installed.\n\n";
        }

        if ( $dist_type eq 'perl' && $dist_version eq 'blead' ) {
            $self->do_install_blead();
        }
        else {
            $self->do_install_release( $dist, $dist_version );
        }

    }

    # else it is some kind of special install:
    elsif ( -d "$dist/.git" ) {
        $self->do_install_git($dist);
    }
    elsif ( -f $dist ) {
        $self->do_install_archive( App::PPerlbrew::Path->new($dist) );
    }
    elsif ( $dist =~ m/^(?:https?|ftp|file)/ ) {    # more protocols needed?
        $self->do_install_url($dist);
    }
    else {
        die "Unknown installation target \"$dist\", abort.\nPlease see `pperlbrew help` "
            . "for the instruction on using the install command.\n\n";
    }

    if ( $self->{switch} ) {
        if ( defined( my $installation_name = $self->{installation_name} ) ) {
            $self->switch_to($installation_name);
        }
        else {
            warn "can't switch, unable to infer final destination name.\n\n";
        }
    }
    return;
}

sub check_and_calculate_variations {
    my $self = shift;
    my @both = @{ $self->{both} };

    if ( $self->{'all-variations'} ) {
        @both = keys %flavor;
    }
    elsif ( $self->{'common-variations'} ) {
        push @both, grep $flavor{$_}{common}, keys %flavor;
    }

    # check the validity of the varitions given via 'both'
    for my $both (@both) {
        $flavor{$both} or die "$both is not a supported flavor.\n\n";
        $self->{$both} and die "options --both $both and --$both can not be used together";
        if ( my $implied_by = $flavor{$both}{implied_by} ) {
            $self->{$implied_by} and die "options --both $both and --$implied_by can not be used together";
        }
    }

    # flavors selected always
    my $start = '';
    $start .= "-$_" for grep $self->{$_}, keys %flavor;

    # make variations
    my @var = $start;
    for my $both (@both) {
        my $append = join( '-', $both, grep defined, $flavor{$both}{implies} );
        push @var, map "$_-$append", @var;
    }

    # normalize the variation names
    @var = map {
        join '-', '', sort { $flavor{$a}{ix} <=> $flavor{$b}{ix} } grep length, split /-+/, $_
    } @var;
    s/(\b\w+\b)(?:-\1)+/$1/g for @var;    # remove duplicate flavors

    # After inspecting perl Configure script this seems to be the most
    # reliable heuristic to determine if perl would have 64bit IVs by
    # default or not:
    if ( $Config::Config{longsize} >= 8 ) {

        # We are in a 64bit platform. 64int and 64all are always set but
        # we don't want them to appear on the final perl name
        s/-64\w+//g for @var;
    }

    # remove duplicated variations
    my %var = map { $_ => 1 } @var;
    sort keys %var;
}

sub run_command_install_multiple {
    my ( $self, @dists ) = @_;

    unless (@dists) {
        $self->run_command_help("install-multiple");
        exit(-1);
    }

    die "--switch can not be used with command install-multiple.\n\n"
        if $self->{switch};
    die "--as can not be used when more than one distribution is given.\n\n"
        if $self->{as} and @dists > 1;

    my @variations = $self->check_and_calculate_variations;
    print join( "\n",
        "Compiling the following distributions:",
        map( "    $_$self->{append}", @dists ),
        "  with the following variations:",
        map( ( /-(.*)/ ? "    $1" : "    default" ), @variations ),
        "", "" );

    my @ok;
    for my $dist (@dists) {
        for my $variation (@variations) {
            local $@;
            eval {
                $self->{$_}                = '' for keys %flavor;
                $self->{$_}                = 1  for split /-/, $variation;
                $self->{variation}         = $variation;
                $self->{installation_name} = undef;

                $self->run_command_install($dist);
                push @ok, $self->{installation_name};
            };
            if ($@) {
                $@ =~ s/\n+$/\n/;
                print "Installation of $dist$variation failed: $@";
            }
        }
    }

    print join( "\n", "", "The following perls have been installed:", map ( "    $_", grep defined, @ok ), "", "" );
    return;
}

sub run_command_download {
    my ( $self, $dist ) = @_;

    if (defined $dist && $dist =~ /^(?:pperl|jperl)-/) {
        require App::PPerlbrew::Runtime;
        print App::PPerlbrew::Runtime::fetch_release($self, $dist), "\n";
        return;
    }
    $dist = $self->resolve_stable_version
        if $dist && $dist eq 'stable';

    my $rd = $self->release_detail($dist);

    my $dist_tarball      = $rd->{tarball_name};
    my $dist_tarball_url  = $rd->{tarball_url};
    my $dist_tarball_path = $self->root->dists($dist_tarball);

    if ( -f $dist_tarball_path && !$self->{force} ) {
        print "$dist_tarball already exists\n";
    }
    else {
        print "Download $dist_tarball_url to $dist_tarball_path\n" unless $self->{quiet};
        my $error = http_download( $dist_tarball_url, $dist_tarball_path );
        if ($error) {
            die "ERROR: Failed to download $dist_tarball_url\n$error\n";
        }
    }
}

sub purify {
    my ( $self, $envname ) = @_;
    my @paths = grep { index( $_, $self->home ) < 0 && index( $_, $self->root ) < 0 } split /:/, $self->env($envname);
    return wantarray ? @paths : join( ":", @paths );
}

sub system_perl_executable {
    my ($self) = @_;

    for my $dir (split /:/, $self->pristine_path) {
        return "$dir/perl" if -f "$dir/perl" && -x _;
    }
    return "";
}

sub system_perl_shebang {
    my ($self) = @_;
    my $exe = $self->system_perl_executable;
    return $exe ? "#!$exe" : "";
}

sub pristine_path {
    my ($self) = @_;
    return $self->purify("PATH");
}

sub pristine_manpath {
    my ($self) = @_;
    return $self->purify("MANPATH");
}

sub run_command_display_system_perl_executable {
    print $_[0]->system_perl_executable . "\n";
}

sub run_command_display_system_perl_shebang {
    print $_[0]->system_perl_shebang . "\n";
}

sub run_command_display_pristine_path {
    print $_[0]->pristine_path . "\n";
}

sub run_command_display_pristine_manpath {
    print $_[0]->pristine_manpath . "\n";
}

sub do_install_archive {
    require File::Basename;

    my $self              = shift;
    my $dist_tarball_path = shift;
    my $dist_version;
    my $installation_name;

    if ( $dist_tarball_path->basename =~ m{(c?perl)-?(5.+)\.tar\.(gz|bz2|xz)\Z} ) {
        my $perl_variant = $1;
        $dist_version      = $2;
        $installation_name = "${perl_variant}-${dist_version}";
    }

    unless ( $dist_version && $installation_name ) {
        die
"Unable to determine perl version from archive filename.\n\nThe archive name should look like perl-5.x.y.tar.gz or perl-5.x.y.tar.bz2 or perl-5.x.y.tar.xz\n";
    }

    my $dist_extracted_path = $self->do_extract_tarball($dist_tarball_path);

    $self->do_install_this( $dist_extracted_path, $dist_version, $installation_name );
}

sub do_install_this {
    my ( $self, $dist_extracted_dir, $dist_version, $installation_name ) = @_;

    my $variation                          = $self->{variation};
    my $append                             = $self->{append};
    my $looks_like_we_are_installing_cperl = $dist_extracted_dir =~ /\/ cperl- /x;

    $self->{dist_extracted_dir} = $dist_extracted_dir;
    $self->{log_file}           = $self->root->child("build.${installation_name}${variation}${append}.log");

    my @d_options     = @{ $self->{D} };
    my @u_options     = @{ $self->{U} };
    my @a_options     = @{ $self->{A} };
    my $sitecustomize = $self->{sitecustomize};
    my $destdir       = $self->{destdir};
    $installation_name = $self->{as} if $self->{as};
    $installation_name .= "$variation$append";

    $self->{installation_name} = $installation_name;

    if ($sitecustomize) {
        die "Could not read sitecustomize file '$sitecustomize'\n"
            unless -r $sitecustomize;
        push @d_options, "usesitecustomize";
    }

    if ( $self->{noman} ) {
        push @d_options, qw/man1dir=none man3dir=none/;
    }

    for my $flavor ( keys %flavor ) {
        $self->{$flavor} and push @d_options, $flavor{$flavor}{d_option};
    }

    my $perlpath = $self->root->perls($installation_name);

    unshift @d_options, qq(prefix=$perlpath);
    push @d_options, "usedevel" if $dist_version =~ /5\.\d[13579]|git|blead/;

    push @d_options, "usecperl" if $looks_like_we_are_installing_cperl;

    my $version = $self->comparable_perl_version($dist_version);
    if ( defined $version and $version < $self->comparable_perl_version('5.6.0') ) {

        # ancient perls do not support -A for Configure
        @a_options = ();
    }
    else {
        unless ( grep { /eval:scriptdir=/ } @a_options ) {
            push @a_options, "eval:scriptdir=${perlpath}/bin";
        }
    }

    print "Installing $dist_extracted_dir into "
        . $self->root->perls($installation_name)->stringify_with_tilde . "\n\n";
    print <<INSTALL if !$self->{verbose};
This could take a while. You can run the following command on another shell to track the status:

  tail -f ${\ $self->{log_file}->stringify_with_tilde }

INSTALL

    my @preconfigure_commands = ( "cd " . shell_quote("$dist_extracted_dir"), "rm -f config.sh Policy.sh" );

    if ((not $self->{"no-patchperl"})
        && (not $looks_like_we_are_installing_cperl)
        && (my $patchperl = maybe_patchperl($self->root))) {
        push @preconfigure_commands, 'chmod -R +w .', shell_quote("$patchperl");
    }

    my $configure_flags = $self->env("PPERLBREW_CONFIGURE_FLAGS") || '-de';

    my @configure_commands = (
        "sh Configure $configure_flags "
            . join( ' ',
            ( map { shell_quote("-D$_") } @d_options ),
            ( map { shell_quote("-U$_") } @u_options ),
            ( map { shell_quote("-A$_") } @a_options ),
            ),
        ( defined $version and $version < $self->comparable_perl_version('5.8.9') )
        ? (shell_quote($^X) . " -i -nle 'print unless /command-line/' makefile x2p/makefile")
        : ()
    );

    my $make           = $ENV{MAKE} || ( $^O eq "solaris" ? 'gmake' : 'make' );
    my @build_commands = ( $make . ' ' . ( $self->{j} ? "-j$self->{j}" : "" ) );

    # Test via "make test_harness" if available so we'll get
    # automatic parallel testing via $HARNESS_OPTIONS. The
    # "test_harness" target was added in 5.7.3, which was the last
    # development release before 5.8.0.
    my $use_harness = ( $dist_version =~ /^5\.(\d+)\.(\d+)/
                        && ( $1 >= 8 || $1 == 7 && $2 == 3 ) )
        || $dist_version eq "blead";
    my $test_target = $use_harness ? "test_harness" : "test";

    local $ENV{TEST_JOBS} = $self->{j}
        if $test_target eq "test_harness" && ( $self->{j} || 1 ) > 1;

    my @install_commands = ( "${make} install" . ( $destdir ? ' ' . shell_quote("DESTDIR=$destdir") : '' ) );
    unshift @install_commands, "${make} $test_target" unless $self->{notest};

    my $cmd = join " && ", ( @preconfigure_commands, @configure_commands, @build_commands, @install_commands );
    if ( $self->run_build_command($cmd) ) {
        my $newperl = $self->root->perls($installation_name)->perl;
        unless ( -e $newperl ) {
            $self->run_command_symlink_executables($installation_name);
        }

        eval { $self->append_log('##### Brew Finished #####') };

        if ($sitecustomize) {
            my $capture = $self->do_capture(shell_quote("$newperl") . " -V:sitelib");
            my ($sitelib) = $capture =~ m/sitelib='([^']*)';/;
            $sitelib = $destdir . $sitelib if $destdir;
            $sitelib = App::PPerlbrew::Path->new($sitelib);
            $sitelib->mkpath;
            my $target = $sitelib->child("sitecustomize.pl");
            open my $dst, ">", $target
                or die "Could not open '$target' for writing: $!\n";
            open my $src, "<", $sitecustomize
                or die "Could not open '$sitecustomize' for reading: $!\n";
            print {$dst} do { local $/; <$src> };
        }

        my $version_file = $self->root->perls($installation_name)->version_file;

        if ( -e $version_file ) {
            $version_file->unlink()
                or die "Could not unlink $version_file file: $!\n";
        }

        print "$installation_name is successfully installed.\n";
    }
    else {
        eval { $self->append_log('##### Brew Failed #####') };
        die $self->INSTALLATION_FAILURE_MESSAGE;
    }
    return;
}

sub run_build_command {
    my ($self, $command) = @_;
    # Configure and make must use the building Perl's libraries. Restore
    # the caller's environment when the build finishes (also on failure).
    local %ENV = %ENV;
    delete @ENV{qw(PERL5LIB PERL5OPT AWKPATH NO_COLOR)};
    my $path = $self->{log_file};
    unless ($self->{verbose}) {
        return $self->do_system("($command) > " . shell_quote("$path") . " 2>&1");
    }

    # A shell pipeline ending in tee returns tee's status, which can hide
    # a failed Configure or make. Stream the output and wait for the build.
    print "$command\n";
    open my $log, '>', "$path" or die "Cannot open $path: $!";
    open my $output, '-|', 'sh', '-c', "($command) 2>&1" or die "Cannot start build: $!";
    while (my $line = <$output>) {
        print {$log} $line or die "Cannot write $path: $!";
        print $line;
    }
    my $success = close $output;
    close $log or die "Cannot close $path: $!";
    return $success;
}

sub do_install_skaji_relocatable_perl {
    my ($self, $detail) = @_;

    my $installation_name = $self->{as} || ("skaji-relocatable-perl-" . $detail->{version});
    my $installation_path = $self->root->perls->child($installation_name);

    die "ERROR: Installation target \"${installation_name}\" already exists\n"
        if $installation_path->exists;

    my $path = $self->root->dists
        ->child("skaji-relocatable-perl")
        ->child($detail->{version})
        ->mkpath()
        ->child($detail->{original_filename});

    if (-f $path) {
        print "Re-using the downloaded $path\n";
    } else {
        my $url = $detail->{url};
        print "Downloading $url as $path\n";
        my $error = http_download( $detail->{url}, $path );
        if ($error) {
            die "Failed to download from $url\nError: $error";
        }
    }

    my $extracted_path = $self->do_extract_skaji_relocatable_perl_tarball($detail, $path);

    system('mv', '--', "$extracted_path", "$installation_path") == 0
        or die "Cannot install $extracted_path at $installation_path: $!";

    print "$installation_name is installed at $installation_path.\n";

    print "$installation_name is successfully installed.\n";
}

sub do_extract_skaji_relocatable_perl_tarball {
    my ($self, $detail, $tarball_path) = @_;

    my $workdir = $self->builddir
        ->child("skaji-relocatable-perl")
        ->child($detail->{version});

    $workdir->rmpath()
        if $workdir->exists();

    $workdir->mkpath();

    return extract_tarball_into($tarball_path, $workdir);
}

sub do_install_program_from_url {
    my ( $self, $url, $program_name, $body_filter ) = @_;

    my $out = $self->root->bin($program_name);

    if ( -f $out && !$self->{force} && !$self->{yes} ) {
        my $ans = prompt( "\n$out already exists, are you sure to override ? [y/N]", "N" );

        if ( $ans !~ /^Y/i ) {
            print "\n$program_name installation skipped.\n\n" unless $self->{quiet};
            return;
        }
    }

    my $body = http_get($url)
        or die "\nERROR: Failed to retrieve $program_name executable.\n\n";

    unless ( $body =~ m{\A#!/}s ) {
        my $x = App::PPerlbrew::Path->new( $self->env('TMPDIR') || "/tmp", "${program_name}.downloaded.$$" );
        my $message =
"\nERROR: The downloaded $program_name program seem to be invalid. Please check if the following URL can be reached correctly\n\n\t$url\n\n...and try again latter.";

        unless ( -f $x ) {
            open my $OUT, ">", $x;
            print $OUT $body;
            close($OUT);
            $message .= "\n\nThe previously downloaded file is saved at $x for manual inspection.\n\n";
        }

        die $message;
    }

    if ( $body_filter && ref($body_filter) eq "CODE" ) {
        $body = $body_filter->($body);
    }

    $self->root->bin->mkpath;
    open my $OUT, '>', $out or die "cannot open file($out): $!";
    print $OUT $body;
    close $OUT;
    chmod 0755, $out;
    print "\n$program_name is installed to\n\n    $out\n\n" unless $self->{quiet};
}

sub do_exit_with_error_code {
    my ( $self, $code ) = @_;
    exit($code);
}

sub do_system_with_exit_code {
    my ( $self, @cmd ) = @_;
    return system(@cmd);
}

sub do_system {
    my ( $self, @cmd ) = @_;
    return !$self->do_system_with_exit_code(@cmd);
}

# Only command stdout is usually needed. Keep stderr separate on disk when
# requested so a noisy child cannot deadlock waiting for a second pipe.
sub capture_output {
    my ($run) = @_;
    my $stage = wantarray ? App::PPerlbrew::TempDir->new : undef;
    my $errors = $stage ? "$stage/stderr" : '/dev/null';
    my $pid = open my $reader, '-|';
    die "Cannot fork to capture output: $!" unless defined $pid;
    unless ($pid) {
        open STDERR, '>', $errors or die "Cannot redirect stderr: $!";
        exit($run->() ? 0 : 1);
    }
    local $/;
    my $stdout = <$reader>;
    my $success = close $reader;
    return $stdout unless wantarray;
    open my $fh, '<', $errors or die "Cannot read $errors: $!";
    return ($stdout, scalar <$fh>, $success);
}

sub do_capture {
    my ($self, @cmd) = @_;
    return capture_output(sub { $self->do_system(@cmd) });
}

sub do_capture_current_perl {
    my ( $self, @cmd ) = @_;
    return $self->do_capture(
        $self->installed_perl_executable( $self->current_perl ),
        @cmd,
    );
}

sub format_perl_version {
    my $self    = shift;
    my $version = shift;
    return sprintf "%d.%d.%d", substr( $version, 0, 1 ), substr( $version, 2, 3 ), substr( $version, 5 ) || 0;
}

sub installed_perls {
    my $self = shift;

    my @result;
    my $root = $self->root;

    for my $installation ( $root->perls->list ) {
        my $name       = $installation->name;
        my $executable = $installation->perl;
        next unless -f $executable;

        my $version_file = $installation->version_file;
        my $ctime        = localtime( ( stat $executable )[10] );    # localtime in scalar context!

        my $orig_version;
        if ( -e $version_file ) {
            open my $fh, '<', $version_file;
            local $/;
            $orig_version = <$fh>;
            chomp $orig_version;
        }
        else {
            $orig_version = `$executable -e 'print \$]'`;
            if ( defined $orig_version and length $orig_version ) {
                if ( open my $fh, '>', $version_file ) {
                    print {$fh} $orig_version;
                }
            }
        }

        push @result,
            {
            name               => $name,
            orig_version       => $orig_version,
            version            => $self->format_perl_version($orig_version),
            is_current         => ( $self->current_perl eq $name ) && !( $self->current_lib ),
            libs               => [$self->local_libs($name)],
            executable         => $executable,
            dir                => $installation,
            comparable_version => $self->comparable_perl_version($orig_version),
            ctime              => $ctime,
            };
    }

    my @sorted = sort {
        (
            $self->{reverse}
            ? ( $a->{comparable_version} <=> $b->{comparable_version} or $b->{name} cmp $a->{name} )
            : ( $b->{comparable_version} <=> $a->{comparable_version} or $a->{name} cmp $b->{name} )
        )
    } @result;
    return @sorted;
}

sub compose_locallib {
    my ( $self, $perl_name, $lib_name ) = @_;
    return join '@', $perl_name, $lib_name;
}

sub decompose_locallib {
    my ( $self, $name ) = @_;
    return split '@', $name;
}

sub enforce_localib {
    my ( $self, $name ) = @_;
    $name =~ s/^/@/ unless $name =~ m/@/;
    return $name;
}

sub local_libs {
    my ( $self, $perl_name ) = @_;

    my $current = $self->current_env;
    my @libs    = map {
        my $name = $_->basename;
        my ( $p, $l ) = $self->decompose_locallib($name);
        +{
            name       => $name,
            is_current => $name eq $current,
            perl_name  => $p,
            lib_name   => $l,
            dir        => $_,
        }
    } $self->home->child("libs")->children;
    if ($perl_name) {
        @libs = grep { $perl_name eq $_->{perl_name} } @libs;
    }
    return @libs;
}

sub is_installed {
    my ( $self, $name ) = @_;

    return grep { $name eq $_->{name} } $self->installed_perls;
}

sub assert_known_installation {
    my ( $self, $name ) = @_;
    return 1 if $self->is_installed($name);
    die "ERROR: The installation \"$name\" is unknown\n\n";
}

# Return a hash of PPERLBREW_* variables
sub pperlbrew_env {
    my ( $self, $name ) = @_;
    my ( $perl_name, $lib_name );

    if ($name) {
        ( $perl_name, $lib_name ) = $self->resolve_installation_name($name);

        unless ($perl_name) {
            die "\nERROR: The installation \"$name\" is unknown.\n\n";
        }

        unless ( !$lib_name || grep { $_->{lib_name} eq $lib_name } $self->local_libs($perl_name) ) {
            die "\nERROR: The lib name \"$lib_name\" is unknown.\n\n";
        }
    }

    my %env = (
        PPERLBREW_VERSION => $VERSION,
        PPERLBREW_PATH    => $self->root->bin,
        PPERLBREW_MANPATH => "",
        PPERLBREW_ROOT    => $self->root
    );

    require local::lib;
    my $pb_home                   = $self->home;
    my $current_local_lib_root    = $self->env("PERL_LOCAL_LIB_ROOT") || "";
    my $current_local_lib_context = local::lib->new;
    my @pperlbrew_local_lib_root   = uniq( grep { /\Q${pb_home}\E/ } split( /:/, $current_local_lib_root ) );
    if ( $current_local_lib_root =~ /^\Q${pb_home}\E/ ) {
        $current_local_lib_context = $current_local_lib_context->activate($_) for @pperlbrew_local_lib_root;
    }

    if ($perl_name) {
        my $installation = $self->root->perls($perl_name);
        if ( -d $installation->child("bin") ) {
            $env{PPERLBREW_PERL} = $perl_name;
            $env{PPERLBREW_PATH} .= ":" . $installation->child("bin");
            $env{PPERLBREW_MANPATH} = $installation->child("man");
        }

        if ($lib_name) {
            $current_local_lib_context = $current_local_lib_context->deactivate($_) for @pperlbrew_local_lib_root;

            my $base = $self->home->child( "libs", "${perl_name}\@${lib_name}" );

            if ( -d $base ) {
                $current_local_lib_context = $current_local_lib_context->activate($base);

                if ( $self->env('PPERLBREW_LIB_PREFIX') ) {
                    unshift
                        @{ $current_local_lib_context->libs },
                        $self->env('PPERLBREW_LIB_PREFIX');
                }

                $env{PPERLBREW_PATH}    = $base->child("bin") . ":" . $env{PPERLBREW_PATH};
                $env{PPERLBREW_MANPATH} = $base->child("man") . ":" . $env{PPERLBREW_MANPATH};
                $env{PPERLBREW_LIB}     = $lib_name;
            }
        }
        else {
            $current_local_lib_context = $current_local_lib_context->deactivate($_) for @pperlbrew_local_lib_root;
            $env{PPERLBREW_LIB} = undef;
        }

        my %ll_env = $current_local_lib_context->build_environment_vars;
        delete $ll_env{PATH};
        for my $key ( keys %ll_env ) {
            $env{$key} = $ll_env{$key};
        }
    }
    else {
        $current_local_lib_context = $current_local_lib_context->deactivate($_) for @pperlbrew_local_lib_root;

        my %ll_env = $current_local_lib_context->build_environment_vars;
        delete $ll_env{PATH};
        for my $key ( keys %ll_env ) {
            $env{$key} = $ll_env{$key};
        }
        $env{PPERLBREW_LIB}  = undef;
        $env{PPERLBREW_PERL} = undef;
    }

    return %env;
}

sub run_command_list {
    my $self       = shift;
    my $is_verbose = $self->{verbose};

    if ( $self->{'no-decoration'} ) {
        for my $i ( $self->installed_perls ) {
            print $i->{name} . "\n";
            for my $lib ( @{ $i->{libs} } ) {
                print $lib->{name} . "\n";
            }
        }
    }
    else {
        for my $i ( $self->installed_perls ) {
            printf "%-2s%-20s %-20s %s\n", $i->{is_current} ? '*' : '', $i->{name},
                (
                  $is_verbose
                ? ( index( $i->{name}, $i->{version} ) < 0 )
                        ? "($i->{version})"
                        : ''
                : ''
                ),
                ( $is_verbose ? "(installed on $i->{ctime})" : '' );

            for my $lib ( @{ $i->{libs} } ) {
                print $lib->{is_current} ? "* " : "  ", $lib->{name}, "\n";
            }
        }
    }

    return 0;
}

sub launch_sub_shell {
    my ( $self, $name ) = @_;
    my $shell = $self->env('SHELL');

    my $shell_opt = "";

    if ( $shell =~ /\/zsh\d?$/ ) {
        $shell_opt = "-d -f";

        if ( $^O eq 'darwin' ) {
            my $root_dir = $self->root;
            print <<"WARNINGONMAC";
--------------------------------------------------------------------------------
WARNING: zsh pperlbrew sub-shell is not working on Mac OSX Lion.

It is known that on MacOS Lion, zsh always resets the value of PATH on launching
a sub-shell. Effectively nullify the changes required by pperlbrew sub-shell. You
may `echo \$PATH` to examine it and if you see pperlbrew related paths are in the
end, instead of in the beginning, you are unfortunate.

You are advised to include the following line to your ~/.zshenv as a better
way to work with pperlbrew:

    source $root_dir/etc/bashrc

--------------------------------------------------------------------------------
WARNINGONMAC

        }
    }

    my %env = ( $self->pperlbrew_env($name), PPERLBREW_SKIP_INIT => 1 );

    unless ( $ENV{PPERLBREW_VERSION} ) {
        my $root = $self->root;

        # The user does not source bashrc/csh in their shell initialization.
        $env{PATH}    = $env{PPERLBREW_PATH} . ":" . join ":", grep { !/$root\/bin/ } split ":", $ENV{PATH};
        $env{MANPATH} = $env{PPERLBREW_MANPATH} . ":" . join ":",
            grep { !/$root\/man/ } ( defined( $ENV{MANPATH} ) ? split( ":", $ENV{MANPATH} ) : () );
    }

    my $command = "env ";
    while ( my ( $k, $v ) = each(%env) ) {
        no warnings "uninitialized";
        $command .= "$k=\"$v\" ";
    }
    $command .= " $shell $shell_opt";

    my $pretty_name = defined($name) ? $name : "the default perl";
    print "\nA sub-shell is launched with $pretty_name as the activated perl. Run 'exit' to finish it.\n\n";
    exec($command);
}

sub run_command_use {
    my $self = shift;
    my $perl = shift;

    if ( !$perl ) {
        my $current = $self->current_env;
        if ($current) {
            print "Currently using $current\n";
        }
        else {
            print "No version in use; defaulting to system\n";
        }
        return;
    }

    $self->launch_sub_shell($perl);

}

sub run_command_switch {
    my ( $self, $dist, $alias ) = @_;

    unless ($dist) {
        my $current = $self->current_env;
        printf "Currently switched %s\n", ( $current ? "to $current" : 'off' );
        return;
    }

    $self->switch_to( $dist, $alias );
}

sub switch_to {
    my ( $self, $dist, $alias ) = @_;

    $self->save_selection($dist);
    print "Switched to $dist.\n" unless $self->{quiet};
}

sub save_selection {
    my ($self, $name) = @_;
    my %env = $self->pperlbrew_env($name);
    my $home = $self->home->mkpath;
    my $code = $self->shell_env({ map { $_ => $env{$_} } grep { /^PPERLBREW_/ } keys %env });
    App::PPerlbrew::TempDir->write_atomic($home, 'init', $code, 0600);
}

sub run_command_off {
    my $self = shift;
    $self->launch_sub_shell;
}

sub run_command_switch_off {
    my $self    = shift;
    $self->save_selection();
    print "\npperlbrew is switched off. Please exit this shell and start a new one to make it effective.\n";
    print
        "To immediately make it effective, run this line in this terminal:\n\n    exec @{[ $self->env('SHELL') ]}\n\n";
}

sub shell_env {
    my ( $self, $env ) = @_;
    my %env = %$env;

    my @statements;
    for my $k ( sort keys %env ) {
        my $v = $env{$k};
        if ( defined($v) && $v ne '' ) {
            $v =~ s/([\\\x22\x24\x60])/\\$1/g;
            push @statements, ["set", $k, $v];
        }
        else {
            push @statements, ["unset", $k];
        }
    }

    my $statements = "";

    if ( !$self->is_shell_csh && $self->current_shell ne 'fish' ) {
        for (@statements) {
            my ( $o, $k, $v ) = @$_;
            if ( $o eq 'unset' ) {
                $statements .= "unset $k\n";
            }
            else {
                $statements .= "export $k=\"$v\"\n";
            }
        }
    }
    else {
        for (@statements) {
            my ( $o, $k, $v ) = @$_;
            if ( $o eq 'unset' ) {
                $statements .= "unsetenv $k\n";
            }
            else {
                $statements .= "setenv $k \"$v\"\n";
            }
        }
    }

    return $statements;
}

sub run_command_env {
    my ( $self, $name ) = @_;

    print $self->shell_env({ $self->pperlbrew_env($name) });
}

sub run_command_symlink_executables {
    my ( $self, @perls ) = @_;
    my $root = $self->root;

    unless (@perls) {
        @perls = map { $_->name } grep { -d $_ && !-l $_ } $root->perls->list;
    }

    for my $perl (@perls) {
        for my $executable ( $root->perls($perl)->bin->children ) {
            my ( $name, $version ) = $executable =~ m/bin\/(.+?)(5\.\d.*)?$/;
            next unless $version;

            $executable->symlink( $root->perls($perl)->bin($name) );
            $executable->symlink( $root->perls($perl)->perl ) if $name eq "cperl";
        }
    }
}

sub run_command_install_patchperl {
    my ($self) = @_;
    $self->do_install_program_from_url(
        'https://raw.githubusercontent.com/gugod/patchperl-packing/6094dd0c9eb3ed5cfab195a7f40f5791cf65ebd2/patchperl',
        'patchperl',
        sub {
            my ($body) = @_;
            $body =~ s/\A#!.+?\n/ "#!$^X\n" /se;
            return $body;
        }
    );
}

sub run_command_install_cpanm {
    my ($self) = @_;
    $self->do_install_program_from_url(
        'https://raw.githubusercontent.com/miyagawa/cpanminus/99cef089c7fc3188a19822f594515dbd5295b855/cpanm',
        'cpanm'
    )
}

sub run_command_install_cpm {
    my ($self) = @_;
    $self->do_install_program_from_url(
        'https://raw.githubusercontent.com/skaji/cpm/bcd4a1072bea4b21f8424eca574b81f627ccd18b/cpm',
        'cpm'
    );
}

sub run_command_self_upgrade {
    my ($self) = @_;

    die "Upgrade App::pperlbrew with the CPAN client that installed it.\n"
        if $self->{cpan_executable};

    my $temp = App::PPerlbrew::TempDir->new;
    my $script = App::PPerlbrew::Path->new("$temp", "install.sh");
    my $base = $ENV{PPERLBREW_RELEASE_URL} || 'https://perl.petamem.com/downloads/pperlbrew';
    my $error = http_download("$base/install.sh", $script);
    die "$error\n" if $error;
    local $ENV{PPERLBREW_ROOT} = "" . $self->root;
    local $ENV{PPERLBREW_HOME} = "" . $self->home;
    my @options = $self->{explicit_force} ? ('--force') : ();
    system('sh', "$script", @options) == 0 or die "pperlbrew installation failed.\n";
}

sub run_command_uninstall {
    my ( $self, $target ) = @_;

    unless ($target) {
        $self->run_command_help("uninstall");
        exit(-1);
    }

    my @installed = $self->installed_perls(@_);

    my ($to_delete) = grep { $_->{name} eq $target } @installed;

    die "'$target' is not installed\n" unless $to_delete;

    my @dir_to_delete;
    for ( @{ $to_delete->{libs} } ) {
        push @dir_to_delete, $_->{dir};
    }
    push @dir_to_delete, $to_delete->{dir};

    my $ans = ( $self->{yes} ) ? "Y" : undef;
    if ( !defined($ans) ) {
        $ans = prompt(
            "\nThe following perl+lib installation(s) will be deleted:\n\n\t"
                . join( "\n\t", @dir_to_delete )
                . "\n\n... are you sure ? [y/N]",
            "N"
        );
    }

    if ( $ans =~ /^Y/i ) {
        for (@dir_to_delete) {
            print "Deleting: $_\n" unless $self->{quiet};
            App::PPerlbrew::Path->new($_)->rmpath;
            print "Deleted:  $_\n" unless $self->{quiet};
        }
    }
    else {
        print "\nOK. Not deleting anything.\n\n";
        return;
    }
}

sub run_command_exec {
    my $self = shift;
    my %opts;

    local (@ARGV) = @{ $self->{original_argv} };

    Getopt::Long::Configure( 'require_order', 'nopass_through' );
    my @command_options = ( 'with=s', 'halt-on-error', 'min=s', 'max=s' );

    $self->parse_cmdline( \%opts, @command_options );
    shift @ARGV;    # "exec"
    $self->parse_cmdline( \%opts, @command_options );

    my @exec_with;
    if ( $opts{with} ) {
        my %installed = map { $_->{name} => $_ } map { ( $_, @{ $_->{libs} } ) } $self->installed_perls;

        my $d    = ( $opts{with} =~ m/ / ) ? qr( +) : qr(,+);
        my @with = grep { $_ } map {
            my ( $p, $l ) = $self->resolve_installation_name($_);
            $p .= "\@$l" if $l;
            $p;
        } split $d, $opts{with};

        @exec_with = map { $installed{$_} } @with;
    }
    else {
        @exec_with = grep {
            not -l $self->root->perls( $_->{name} );    # Skip Aliases
        } map { ( $_, @{ $_->{libs} } ) } $self->installed_perls;
    }

    if ( $opts{min} ) {

        # TODO use comparable version.
        # For now, it doesn't produce consistent results for 5.026001 and 5.26.1
        @exec_with = grep { $_->{orig_version} >= $opts{min} } @exec_with;
    }

    if ( $opts{max} ) {
        @exec_with = grep { $_->{orig_version} <= $opts{max} } @exec_with;
    }

    if ( 0 == @exec_with ) {
        print "No perl installation found.\n" unless $self->{quiet};
    }

    my $no_header = 0;
    if ( 1 == @exec_with ) {
        $no_header = 1;
    }

    my $overall_success = 1;
    for my $i (@exec_with) {
        my %env = $self->pperlbrew_env( $i->{name} );
        next if !$env{PPERLBREW_PERL};

        local %ENV = %ENV;
        $ENV{$_}       = defined $env{$_} ? $env{$_} : '' for keys %env;
        $ENV{PATH}     = join( ':', $env{PPERLBREW_PATH},    $ENV{PATH} );
        $ENV{MANPATH}  = join( ':', $env{PPERLBREW_MANPATH}, $ENV{MANPATH} || "" );
        $ENV{PERL5LIB} = $env{PERL5LIB} || "";

        print "$i->{name}\n==========\n" unless $no_header || $self->{quiet};

        if ( my $err = $self->do_system_with_exit_code(@ARGV) ) {
            my $exit_code = $err >> 8;

         # return 255 for case when process was terminated with signal, in that case real exit code is useless and weird
            $exit_code       = 255 if $exit_code > 255;
            $overall_success = 0;

            unless ( $self->{quiet} ) {
                print "Command terminated with non-zero status.\n";

                print STDERR "Command ["
                    . join( ' ', map { /\s/ ? "'$_'" : $_ } @ARGV )
                    .    # trying reverse shell escapes - quote arguments containing spaces
                    "] terminated with exit code $exit_code (\$? = $err) under the following perl environment:\n";
                print STDERR $self->format_info_output;
            }

            $self->do_exit_with_error_code($exit_code) if ( $opts{'halt-on-error'} );
        }
        print "\n" unless $self->{quiet} || $no_header;
    }
    $self->do_exit_with_error_code(1) unless $overall_success;
}

sub run_command_clean {
    my ($self)     = @_;
    my $root       = $self->root;
    my @build_dirs = $root->build->children;

    for my $dir (@build_dirs) {
        print "Removing $dir\n";
        App::PPerlbrew::Path->new($dir)->rmpath;
    }

    my @tarballs = $root->dists->children;
    for my $file (@tarballs) {
        print "Removing $file\n";
        $file->unlink;
    }

    print "\nDone\n";
}

sub run_command_alias {
    my ( $self, $cmd, $name, $alias ) = @_;

    if (!$cmd || $cmd eq 'help') {
        $self->run_command_help("alias");
        return if $cmd;
        exit(-1);
    }
    die "\nERROR: Unrecognized action: `${cmd}`.\n\n"
        unless $cmd eq 'create' || $cmd eq 'rename' || $cmd eq 'delete';
    die "Usage: pperlbrew alias $cmd <name>\n" unless defined $name;
    validate_installation_name($name);
    my $path_name = $self->root->perls($name);
    my $path_alias;
    if ($cmd ne 'delete') {
        die "Usage: pperlbrew alias $cmd <name> <alias>\n" unless defined $alias;
        validate_installation_name($alias);
        die "An alias must have a different name from its target.\n" if $name eq $alias;
        $path_alias = $self->root->perls($alias);
    }

    if ( defined $path_alias && -e $path_alias && !-l $path_alias ) {
        die "\nABORT: The installation name `$alias` is not an alias, cannot override.\n\n";
    }

    if ( $cmd eq 'create' ) {
        $self->assert_known_installation($name);
        if (-l $path_alias) {
            die "\nABORT: The installation `${alias}` already exists. Cannot override.\n\n"
                unless $self->{force};
            # Replace an existing link only after its replacement exists.
            my $stage = App::PPerlbrew::TempDir->new($self->root->perls);
            symlink("$path_name", "$stage/alias") or die "Cannot stage alias $alias: $!";
            rename("$stage/alias", "$path_alias") or die "Cannot replace alias $alias: $!";
        } else {
            symlink("$path_name", "$path_alias") or die "Cannot create alias $alias: $!";
        }
    }
    elsif ( $cmd eq 'delete' ) {
        $self->assert_known_installation($name);

        unless ( -l $path_name ) {
            die "\nABORT: The installation name `$name` is not an alias, cannot remove.\n\n";
        }

        $path_name->unlink or die "Cannot delete alias $name: $!";
    }
    elsif ( $cmd eq 'rename' ) {
        $self->assert_known_installation($name);

        unless ( -l $path_name ) {
            die "\nABORT: The installation name `$name` is not an alias, cannot rename.\n\n";
        }

        if ( -l $path_alias && !$self->{force} ) {
            die "\nABORT: The alias `$alias` already exists, cannot rename to it.\n\n";
        }

        rename( $path_name, $path_alias ) or die "Cannot rename alias $name to $alias: $!";
    }
}

sub run_command_display_bashrc {
    print $_[0]->BASHRC_CONTENT;
}

sub run_command_display_cshrc {
    print CSHRC_CONTENT();
}

sub run_command_display_installation_failure_message {
    my ($self) = @_;
}

sub run_command_lib {
    my ( $self, $subcommand, @args ) = @_;

    unless ($subcommand) {
        $self->run_command_help("lib");
        exit(-1);
    }

    my $sub = "run_command_lib_$subcommand";
    if ( $self->can($sub) ) {
        $self->$sub(@args);
    }
    else {
        print "Unknown command: $subcommand\n";
    }
}

sub run_command_lib_create {
    my ( $self, $name ) = @_;

    die "ERROR: No lib name\n", $self->run_command_help( "lib", undef, 'return_text' ) unless $name;

    $name = $self->enforce_localib($name);

    my ( $perl_name, $lib_name ) = $self->resolve_installation_name($name);

    if ( !$perl_name ) {
        my ( $perl_name, $lib_name ) = $self->decompose_locallib($name);
        die "ERROR: '$perl_name' is not installed yet, '$name' cannot be created.\n";
    }

    my $fullname = $self->compose_locallib( $perl_name, $lib_name );
    my $dir      = $self->home->child( "libs", $fullname );

    if ( -d $dir ) {
        die "$fullname is already there.\n";
    }

    $dir->mkpath;

    print "lib '$fullname' is created.\n" unless $self->{quiet};

    return;
}

sub run_command_lib_delete {
    my ( $self, $name ) = @_;

    die "ERROR: No lib to delete\n", $self->run_command_help( "lib", undef, 'return_text' ) unless $name;

    $name = $self->enforce_localib($name);

    my ( $perl_name, $lib_name ) = $self->resolve_installation_name($name);

    my $fullname = $self->compose_locallib( $perl_name, $lib_name );

    my $current = $self->current_env;

    my $dir = $self->home->child( "libs", $fullname );

    if ( -d $dir ) {

        if ( $fullname eq $current ) {
            die "$fullname is currently being used in the current shell, it cannot be deleted.\n";
        }

        $dir->rmpath;

        print "lib '$fullname' is deleted.\n"
            unless $self->{quiet};
    }
    else {
        die "ERROR: '$fullname' does not exist.\n";
    }

    return;
}

sub run_command_lib_list {
    my ($self) = @_;
    my $dir = $self->home->child("libs");
    return unless -d $dir;

    opendir my $dh, $dir or die "open $dir failed: $!";
    my @libs = grep { !/^\./ && /\@/ } readdir($dh);

    my $current = $self->current_env;
    for (@libs) {
        print $current eq $_ ? "* " : "  ";
        print "$_\n";
    }
}

sub run_command_upgrade_perl {
    my ($self) = @_;

    my $PERL_VERSION_RE = qr/(\d+)\.(\d+)\.(\d+)/;

    my ($current) = grep { $_->{is_current} } $self->installed_perls;

    unless ( defined $current ) {
        print "no pperlbrew environment is currently in use\n";
        exit(1);
    }

    die "Choose a $current->{name} replacement with 'pperlbrew install'.\n"
        if -e $current->{dir}->bin('pperl') || -e $current->{dir}->bin('jperl');
    my ( $major, $minor, $release );

    if ( $current->{version} =~ /^$PERL_VERSION_RE$/ ) {
        ( $major, $minor, $release ) = ( $1, $2, $3 );
    }
    else {
        print "unable to parse version '$current->{version}'\n";
        exit(1);
    }

    my @available = grep { /^perl-$major\.$minor/ } $self->available_perls;

    my $latest_available_perl = $release;

    foreach my $perl (@available) {
        if ( $perl =~ /^perl-$PERL_VERSION_RE$/ ) {
            my $this_release = $3;
            if ( $this_release > $latest_available_perl ) {
                $latest_available_perl = $this_release;
            }
        }
    }

    if ( $latest_available_perl == $release ) {
        print "This pperlbrew environment ($current->{name}) is already up-to-date.\n";
        exit(0);
    }

    my $dist_version = "$major.$minor.$latest_available_perl";
    my $dist         = "perl-$dist_version";

    print "Upgrading $current->{name} to $dist_version\n" unless $self->{quiet};
    local $self->{as}        = $current->{name};
    local $self->{dist_name} = $dist;

    my @d_options  = map { '-D' . $flavor{$_}->{d_option} } keys %flavor;
    my %sub_config = map { $_ => $Config{$_} } grep { /^config_arg\d/ } keys %Config;
    for my $value ( values %sub_config ) {
        my $value_wo_D = $value;
        $value_wo_D =~ s/^-D//;
        push @{ $self->{D} }, $value_wo_D if grep { /$value/ } @d_options;
    }

    $self->do_install_release( $dist, $dist_version );
}

sub list_modules {
    my ( $self, $env ) = @_;

    $env ||= $self->current_env;
    my ($stdout, $stderr, $success) = capture_output(sub {
        __PACKAGE__->new('--quiet', 'exec', '--with', $env, 'perl', '-MExtUtils::Installed', '-le',
            'BEGIN{@INC=grep {$_ ne q!.!} @INC}; print for ExtUtils::Installed->new->modules;',
        )->run;
        return 1;
    });

    unless ($success) {
        unless ( $self->{quiet} ) {
            print STDERR "Failed to retrieve the list of installed modules.\n";
            if ( $self->{verbose} ) {
                print STDERR "STDOUT\n======\n$stdout\nSTDERR\n======\n$stderr\n";
            }
        }
        return [];
    }

    my %rename = (
        "ack"                    => "App::Ack",
        "libwww::perl"           => "LWP",
        "libintl-perl"           => "Locale::Messages",
        "Role::Identifiable"     => "Role::Identifiable::HasTags",
        "TAP::Harness::Multiple" => "TAP::Harness::ReportByDescription",
    );

    return [map { $rename{$_} || $_ } grep { $_ ne "Perl" } split( /\n/, $stdout )];
}

sub run_command_list_modules {
    my ($self) = @_;
    my ( $modules, $error ) = $self->list_modules();
    print "$_\n" for @$modules;
}

sub resolve_installation_name {
    my ( $self, $name ) = @_;
    die "App::pperlbrew->resolve_installation_name requires one argument." unless $name;

    my ( $perl_name, $lib_name ) = $self->decompose_locallib($name);
    $perl_name = $name unless $lib_name;
    $perl_name ||= $self->current_perl;

    if ( !$self->is_installed($perl_name) ) {
        if ( $self->is_installed("perl-${perl_name}") ) {
            $perl_name = "perl-${perl_name}";
        }
        else {
            return undef;
        }
    }

    return wantarray ? ( $perl_name, $lib_name ) : $perl_name;
}

# Resolve the optional source before enumerating its modules. Passing the
# resulting names as arguments keeps CPAN installation in the destination.
sub run_command_clone_modules {
    my $self = shift;
    my $dst_perl = pop || $self->current_env;
    my $src_perl = pop || $self->current_env;

    # check source and destination do exist
    undef $src_perl if ( !$self->resolve_installation_name($src_perl) );
    undef $dst_perl if ( !$self->resolve_installation_name($dst_perl) );

    if (   !$src_perl
        || !$dst_perl
        || $src_perl eq $dst_perl )
    {
        # cannot understand from where to where or
        # the user did specify the same versions
        $self->run_command_help('clone-modules');
        exit(-1);
    }

    my @modules_to_install = @{ $self->list_modules($src_perl) };

    unless (@modules_to_install) {
        print "\nNo modules installed on $src_perl !\n" unless $self->{quiet};
        return;
    }

    my $count = scalar @modules_to_install;
    print "\nInstalling $count modules from $src_perl to $dst_perl ...\n"
        unless $self->{quiet};

    my @args = ( qw(--quiet exec --with), $dst_perl, 'cpanm' );
    push @args, '--notest' if $self->{notest};
    push @args, @modules_to_install;

    __PACKAGE__->new(@args)->run;
}

sub format_info_output {
    my ( $self, $module ) = @_;

    my $out = '';

    $out .= "Current perl:\n";
    if ( $self->current_perl ) {
        $out .= "  Name: " . $self->current_env . "\n";
        $out .= "  Path: " . $self->installed_perl_executable( $self->current_perl ) . "\n";
        $out .= "  Config: " . $self->configure_args( $self->current_perl ) . "\n";
        $out .= join(
            '',
            "  Compiled at: ",
            (
                map { /  Compiled at (.+)\n/ ? $1 : () }
                    `@{[ $self->installed_perl_executable($self->current_perl) ]} -V`
            ),
            "\n"
        );
    }
    else {
        my $exe = $self->system_perl_executable;
        $out .= $exe ? "Using system perl.\nShebang: #!$exe\n" : "No system perl in PATH.\n";
    }

    $out .= "\npperlbrew:\n";
    $out .= "  version: " . $self->VERSION . "\n";
    $out .= "  ENV:\n";
    for ( map { "PPERLBREW_$_" } qw(ROOT HOME PATH MANPATH) ) {
        $out .= "    $_: " . ( $self->env($_) || "" ) . "\n";
    }

    if ($module) {
        my $code =
qq{eval "require $module" and do { (my \$f = "$module") =~ s<::></>g; \$f .= ".pm"; print "$module\n  Location: \$INC{\$f}\n  Version: " . ($module->VERSION ? $module->VERSION : "no VERSION specified" ) } or do { print "$module could not be found, is it installed?" } };
        $out .=
            "\nModule: " . $self->do_capture_current_perl( '-le', $code );
    }

    $out;
}

sub run_command_info {
    my ($self) = shift;
    print $self->format_info_output(@_);
}

sub run_command_make_shim {
    my ($self, $program) = @_;

    unless ($program) {
        $self->run_command_help("make-shim");
        return;
    }

    my $output = $self->{output} || $program;

    if (-f $output) {
        die "ERROR: $program already exists under current directory.\n";
    }

    my $current_env = $self->current_env
        or die "ERROR: pperlbrew is not activated. make-shim requires an pperlbrew environment to be activated.\nRead the usage by running: pperlbrew help make-shim\n";

    my %env = $self->pperlbrew_env( $current_env );

    my $shebang = '#!' . $self->env('SHELL');
    my $preemble = $self->shell_env(\%env);
    my $path = $self->shell_env({ PATH => $env{"PPERLBREW_PATH"} . ":" . $self->env("PATH") });
    my $shim = join(
        "\n",
        $shebang,
        $preemble,
        $path,
        'exec ' . $program . ' "$@"',
        "\n"
    );

    open my $fh, ">", "$output" or die $!;
    print $fh $shim;
    close $fh;
    chmod 0755, $output;

    if ( $self->{verbose} ) {
        print "The shim $output is made.\n";
    }
}

sub run_command_make_pp {
    my ($self, $program) = @_;

    my $current_env = $self->current_env
        or die "ERROR: pperlbrew is not activated. make-pp requires an pperlbrew environment to be activated.\nRead the usage by running: pperlbrew help make-pp\n";
    my $path_pp = $self->whereis_in_env("pp", $current_env)
            or die "ERROR: pp cannot be found in $current_env";

    my $input = $self->{input};
    my $output = $self->{output};

    unless ($input && $output) {
        $self->run_command_help("make-pp");
        return;
    }

    unless (-f $input) {
        die "ERROR: The specified input $input do not exists\n";
    }

    if (-f $output) {
        die "ERROR: $output already exists.\n";
    }

    my $sitelib = $self->do_capture_current_perl(
        '-MConfig',
        '-e',
        'print $Config{sitelibexp}',
    );

    my $privlib = $self->do_capture_current_perl(
        '-MConfig',
        '-e',
        'print $Config{privlibexp}',
    );

    my $locallib;
    if ($self->current_lib) {
        require local::lib;
        my ($current_lib) = grep { $_->{is_current} } $self->local_libs();
        my @llpaths = sort { length($a) <=> length($b) }
            local::lib->lib_paths_for( $current_lib->{dir} );
        $locallib = $llpaths[0];
    }

    my $perlversion = $self->do_capture_current_perl(
        '-MConfig',
        '-e',
        'print $Config{version}',
    );

    my @cmd = (
        $path_pp,
        "-B", # core modules
        "-a", "$privlib;$perlversion",
        "-a", "$sitelib;$perlversion",
        ($locallib ? ("-a", "$locallib;$perlversion") : ()),
        "-z", "9",
        "-o", $output,
        $input,
    );

    $self->do_system(@cmd);
}

sub whereis_in_env {
    my ($self, $program, $env) = @_;
    my %env = $self->pperlbrew_env( $env );
    my @paths = split /:/, $env{PPERLBREW_PATH};

    my ($path) = grep { -x $_ } map { App::PPerlbrew::Path->new($_, $program) } @paths;

    return $path;
}


sub BASHRC_CONTENT {
    my ($self) = @_;
    my $root = shell_quote($self->root->stringify);
    my $command = $self->{cpan_executable} || $self->root->bin("pperlbrew")->stringify;
    open my $fh, '<', "$App::PPerlbrew::Util::SHARE_DIR/shrc" or die "Cannot open shrc: $!";
    local $/;
    return "export PPERLBREW_SHELLRC_VERSION=$VERSION\n" .
           "export PPERLBREW_ROOT=$root\n" .
           "_pperlbrew_executable=" . shell_quote($command) . "\n" . <$fh>;
}

sub BASH_COMPLETION_CONTENT() {
    return <<'COMPLETION';
if [[ -n ${ZSH_VERSION-} ]]; then
    autoload -U +X bashcompinit && bashcompinit
fi

export PPERLBREW="command pperlbrew"
_pperlbrew_compgen()
{
    COMPREPLY=( $($PPERLBREW --shell-helper compgen $COMP_CWORD ${COMP_WORDS[*]}) )
}
complete -F _pperlbrew_compgen pperlbrew
COMPLETION
}

sub PPERLBREW_FISH_CONTENT {
    my $runtime = $^X;
    $runtime =~ s/([\\'])/\\$1/g;
    return "function __pperlbrew_runtime\n    '$runtime' \$argv\nend\n" . "set -x PPERLBREW_SHELLRC_VERSION $VERSION\n" . <<'END';

function __pperlbrew_shell_helper
    command "$pperlbrew_command" --shell-helper $argv
end

function __pperlbrew_reinit
    if not test -d "$PPERLBREW_HOME"
        mkdir -p "$PPERLBREW_HOME"
    end

    echo '# DO NOT EDIT THIS FILE' > "$PPERLBREW_HOME/init"
    __pperlbrew_shell_helper env $argv[1] | \grep PPERLBREW_ >> "$PPERLBREW_HOME/init"
    __source_init
    __pperlbrew_set_path
end

function __pperlbrew_set_path
    set -l MANPATH_WITHOUT_PPERLBREW (__pperlbrew_runtime -e 'print join ":", grep { index($_, $ENV{PPERLBREW_HOME}) < 0 } grep { index($_, $ENV{PPERLBREW_ROOT}) < 0 } split/:/,qx(manpath 2> /dev/null);')

    if test -n "$PPERLBREW_MANPATH"
        set -l PPERLBREW_MANPATH $PPERLBREW_MANPATH":"
        set -x MANPATH {$PPERLBREW_MANPATH}{$MANPATH_WITHOUT_PPERLBREW}
    else
        set -x MANPATH $MANPATH_WITHOUT_PPERLBREW
    end

    set -l PATH_WITHOUT_PPERLBREW (__pperlbrew_shell_helper display-pristine-path | __pperlbrew_runtime -pe'y/:/ /')

    # silencing stderr in case there's a non-existent path in $PATH (see GH#446)
    if test -n "$PPERLBREW_PATH"
        set -x PPERLBREW_PATH (echo $PPERLBREW_PATH | __pperlbrew_runtime -pe 'y/:/ /' )
        eval set -x PATH $PPERLBREW_PATH $PATH_WITHOUT_PPERLBREW 2> /dev/null
    else
        eval set -x PATH $PPERLBREW_ROOT/bin $PATH_WITHOUT_PPERLBREW 2> /dev/null
    end
end

function __pperlbrew_set_env
    set -l code (__pperlbrew_shell_helper env $argv | __pperlbrew_runtime -pe 's/^(export|setenv)/set -xg/; s/=/ /; s/^unset(env)* (.*)/if test -n "\$$2"; set -eg $2; end/; s/$/;/; y/:/ /')

    if test -z "$code"
        return 0;
    else
        eval $code
    end
end

function __pperlbrew_activate
    functions -e perl

    if test -n "$PPERLBREW_PERL"
        if test -z "$PPERLBREW_LIB"
            __pperlbrew_set_env $PPERLBREW_PERL
        else
            __pperlbrew_set_env $PPERLBREW_PERL@$PPERLBREW_LIB
        end
    end

    __pperlbrew_set_path
end

function __pperlbrew_deactivate
    __pperlbrew_set_env
    set -x PPERLBREW_PERL
    set -x PPERLBREW_LIB
    set -x PPERLBREW_PATH
    __pperlbrew_set_path
end

function pperlbrew

    if test (count $argv) -eq 0
        __pperlbrew_shell_helper check
        echo "    Usage: pperlbrew <command> [options] [arguments]"
        echo "       or: pperlbrew help"
        return 1
    end

    switch $argv[1]
        case use
            __pperlbrew_shell_helper check
            if test ( count $argv ) -eq 1
                if test -z "$PPERLBREW_PERL"
                    echo "Currently using system perl"
                else
                    echo "Currently using $PPERLBREW_PERL"
                end
            else
                __pperlbrew_set_env $argv[2]
                if test "$status" -eq 0
                    __pperlbrew_set_path
                end
            end

        case switch
            if test ( count $argv ) -eq 1
                command pperlbrew switch
            else
                pperlbrew use $argv[2]
                if test "$status" -eq 0
                    __pperlbrew_reinit $argv[2]
                end
            end

        case off
            __pperlbrew_shell_helper check
            set -l save_opt
            set -l force_opt
            set -l exit_status 0

            set -e argv[1]
            while test (count $argv) -gt 0; and test "$exit_status" = 0
                switch $argv[1]
                    case -s
                        set save_opt 1
                    case -f
                        set force_opt 1
                    case -sf -fs
                        set save_opt 1
                        set force_opt 1
                    case '*'
                        echo "invalid option: $argv[1]"
                        set exit_status 1
                end
                set -e argv[1]
            end

            if test "$exit_status" = 0
                if test "$save_opt" = 1
                    if set -q PPERLBREW_PERL_LAST; and test -n "$PPERLBREW_PERL_LAST"
                        if test "$force_opt" != 1
                            echo "PPERLBREW_PERL_LAST already set to '$PPERLBREW_PERL_LAST'. Add '-f' option to override."
                            return 1
                        end
                    end
                    if test "$exit_status" = 0
                        set -gx PPERLBREW_PERL_LAST $PPERLBREW_PERL
                    end
                end
            end

            if test "$exit_status" = 0
                __pperlbrew_deactivate
            end
            echo "pperlbrew is turned off."

        case on
            __pperlbrew_shell_helper check
            if test -z "$PPERLBREW_PERL_LAST"
                echo "Sorry, PPERLBREW_PERL_LAST is not set, cannot turn on last pperlbrew installation you were using."
                false
            else
                __pperlbrew_set_env "$PPERLBREW_PERL_LAST"
                if test "$status" -eq 0
                    __pperlbrew_set_path
                    echo "pperlbrew $PPERLBREW_PERL_LAST is restored."
                    set -e PPERLBREW_PERL_LAST
                end
            end


        case switch-off
            __pperlbrew_shell_helper check
            __pperlbrew_deactivate
            __pperlbrew_reinit
            echo "pperlbrew is switched off."

        case '*'
            command pperlbrew $argv
    end
end

function __source_init
    __pperlbrew_runtime -pe 's/^(export|setenv)/set -xg/; s/^unset(env)* (.*)/if test -n "\$$2"; set -eg $2; end/; s/=/ /; s/$/;/;' "$PPERLBREW_HOME/init" | source
end

if test -z "$PPERLBREW_ROOT"
    set -x PPERLBREW_ROOT "$HOME/perl5/pperlbrew"
end

if test -z "$PPERLBREW_HOME"
    set -x PPERLBREW_HOME "$HOME/.pperlbrew"
end

if test -z "$PPERLBREW_SKIP_INIT" -a -f "$PPERLBREW_HOME/init"
    __source_init
end

set pperlbrew_bin_path "$PPERLBREW_ROOT/bin"

if test -f "$pperlbrew_bin_path/pperlbrew"
    set pperlbrew_command "$pperlbrew_bin_path/pperlbrew"
else
    set pperlbrew_command pperlbrew
end

set -e pperlbrew_bin_path

__pperlbrew_activate

## autocomplete stuff #############################################

function __fish_pperlbrew_needs_command
  set cmd (commandline -opc)
  if test (count $cmd) -eq 1 -a $cmd[1] = 'pperlbrew'
    return 0
  end
  return 1
end

function __fish_pperlbrew_using_command
  set cmd (commandline -opc)
  if test (count $cmd) -gt 1
    if [ $argv[1] = $cmd[2] ]
      return 0
    end
  end
end

for com in (__pperlbrew_shell_helper help | __pperlbrew_runtime -ne'print lc if s/^COMMAND:\s+//')
    complete -f -c pperlbrew -n '__fish_pperlbrew_needs_command' -a $com
end

for com in switch use;
    complete -f -c pperlbrew -n "__fish_pperlbrew_using_command $com" \
        -a '(__pperlbrew_shell_helper list | __pperlbrew_runtime -pe\'s/\*?\s*(\S+).*/$1/\')'
end

END
}

sub CSH_WRAPPER_CONTENT {
    return <<'WRAPPER';
set pperlbrew_exit_status=0

if ( "$1" =~ -* ) then
    set pperlbrew_short_option="$1"
    shift
else
    set pperlbrew_short_option=""
endif

switch ( "$1" )
    case use:
        \pperlbrew --shell-helper check
        if ( $%2 == 0 ) then
            if ( $?PPERLBREW_PERL == 0 ) then
                echo "Currently using system perl"
            else
                if ( $%PPERLBREW_PERL == 0 ) then
                    echo "Currently using system perl"
                else
                    echo "Currently using $PPERLBREW_PERL"
                endif
            endif
        else
            set pperlbrew_line_count=0
            foreach pperlbrew_line ( "`\pperlbrew --shell-helper env $2:q`" )
                eval "$pperlbrew_line"
                @ pperlbrew_line_count++
            end
            if ( $pperlbrew_line_count == 0 ) then
                set pperlbrew_exit_status=1
            else
                source "$PPERLBREW_ROOT/etc/csh_set_path"
            endif
        endif
        breaksw

    case switch:
        if ( $%2 == 0 ) then
            \pperlbrew switch
        else
            pperlbrew use "$2" && source "$PPERLBREW_ROOT/etc/csh_reinit" "$2"
        endif
        breaksw

    case off:
        \pperlbrew --shell-helper check
        set save_opt = 0
        set force_opt = 0
        set exit_status = 0

        shift argv
        while ( $#argv > 0 && $exit_status == 0 )
            switch ( "$argv[1]" )
                case "-s":
                    set save_opt = 1
                    breaksw

                case "-f":
                    set force_opt = 1
                    breaksw

                case "-sf":
                case "-fs":
                    set save_opt = 1
                    set force_opt = 1
                    breaksw

                default:
                    echo "invalid option: $argv[1]"
                    set exit_status = 1
                    breaksw
            endsw
            shift argv
        end

        if ( $exit_status == 0 ) then
            if ( $save_opt == 1 ) then
                if ( $?PPERLBREW_PERL_LAST ) then
                    if ( $force_opt != 1 ) then
                        echo "PPERLBREW_PERL_LAST already set to '$PPERLBREW_PERL_LAST'. Add '-f' option to override."
                        set exit_status = 1
                    endif
                endif
                if ( $exit_status == 0 ) then
                    setenv PPERLBREW_PERL_LAST "$PPERLBREW_PERL"
                endif
            endif
        endif

        if ( $exit_status == 0 ) then
            unsetenv PPERLBREW_PERL
            foreach pperlbrew_line ( "`\pperlbrew --shell-helper env`" )
                eval "$pperlbrew_line"
            end
            source "$PPERLBREW_ROOT/etc/csh_set_path"
            echo "pperlbrew is turned off."
        endif

        breaksw

    case on:
        \pperlbrew --shell-helper check
        set pperlbrew_exit_status=0
        if (! $?PPERLBREW_PERL_LAST) then
            echo "Sorry, PPERLBREW_PERL_LAST is not set, cannot turn on last pperlbrew installation you were using."
            set pperlbrew_exit_status=1
        else
            set pperlbrew_line_count=0
            foreach pperlbrew_line ( "`\pperlbrew --shell-helper env $PPERLBREW_PERL_LAST:q`" )
                eval "$pperlbrew_line"
                @ pperlbrew_line_count++
            end
            if ( $pperlbrew_line_count == 0 ) then
                set pperlbrew_exit_status=1
            else
                source "$PPERLBREW_ROOT/etc/csh_set_path"
                set pperlbrew_exit_status="$?"
                echo "pperlbrew $PPERLBREW_PERL_LAST is restored."
                unsetenv PPERLBREW_PERL_LAST
            endif
        endif

        breaksw

    case switch-off:
        \pperlbrew --shell-helper check
        unsetenv PPERLBREW_PERL
        source "$PPERLBREW_ROOT/etc/csh_reinit" ''
        echo "pperlbrew is switched off."
        breaksw

    default:
        \pperlbrew $pperlbrew_short_option:q $argv:q
        set pperlbrew_exit_status=$?
        breaksw
endsw
rehash
exit $pperlbrew_exit_status
WRAPPER
}

sub CSH_REINIT_CONTENT {
    return <<'REINIT';
if ( ! -d "$PPERLBREW_HOME" ) then
    mkdir -p "$PPERLBREW_HOME"
endif

echo '# DO NOT EDIT THIS FILE' >! "$PPERLBREW_HOME/init"
\pperlbrew --shell-helper env $1 >> "$PPERLBREW_HOME/init"
source "$PPERLBREW_HOME/init"
source "$PPERLBREW_ROOT/etc/csh_set_path"
REINIT
}

sub CSH_SET_PATH_CONTENT {
    my $runtime = $^X;
    $runtime =~ s/'/'\\''/g;
    return "set pperlbrew_runtime='$runtime'\n" . <<'SETPATH';
unalias perl

if ( $?PPERLBREW_PATH == 0 ) then
    setenv PPERLBREW_PATH "$PPERLBREW_ROOT/bin"
endif

setenv PATH_WITHOUT_PPERLBREW `"$pperlbrew_runtime" -e 'print join ":", grep { index($_, $ENV{PPERLBREW_ROOT}) } split/:/,$ENV{PATH};'`
setenv PATH "${PPERLBREW_PATH}:${PATH_WITHOUT_PPERLBREW}"

setenv MANPATH_WITHOUT_PPERLBREW `"$pperlbrew_runtime" -e 'print join ":", grep { index($_, $ENV{PPERLBREW_ROOT}) } split/:/,qx(manpath 2> /dev/null);'`
if ( $?PPERLBREW_MANPATH == 1 ) then
    setenv MANPATH "${PPERLBREW_MANPATH}:${MANPATH_WITHOUT_PPERLBREW}"
else
    setenv MANPATH "${MANPATH_WITHOUT_PPERLBREW}"
endif
SETPATH
}

sub CSHRC_CONTENT {
    return "setenv PPERLBREW_SHELLRC_VERSION $VERSION\n\n" . <<'CSHRC';

if ( $?PPERLBREW_HOME == 0 ) then
    setenv PPERLBREW_HOME "$HOME/.pperlbrew"
endif

if ( $?PPERLBREW_ROOT == 0 ) then
    setenv PPERLBREW_ROOT "$HOME/perl5/pperlbrew"
endif

if ( $?PPERLBREW_SKIP_INIT == 0 ) then
    if ( -f "$PPERLBREW_HOME/init" ) then
        source "$PPERLBREW_HOME/init"
    endif
endif

if ( $?PPERLBREW_PATH == 0 ) then
    setenv PPERLBREW_PATH "$PPERLBREW_ROOT/bin"
endif

source "$PPERLBREW_ROOT/etc/csh_set_path"
alias pperlbrew 'source "$PPERLBREW_ROOT/etc/csh_wrapper" \!*'
CSHRC

}

sub append_log {
    my ( $self, $message ) = @_;
    my $log_handler;
    open( $log_handler, '>>', $self->{log_file} )
        or die "Cannot open log file for appending: $!";
    print $log_handler "$message\n";
    close($log_handler);
}

sub INSTALLATION_FAILURE_MESSAGE {
    my ($self) = @_;
    return <<FAIL;
Installation process failed. To spot any issues, check

  $self->{log_file}

If some perl tests failed and you still want to install this distribution anyway,
do:

  (cd $self->{dist_extracted_dir}; make install)

You might also want to try upgrading patchperl before trying again:

  pperlbrew install-patchperl

Generally, if you need to install a perl distribution known to have minor test
failures, do one of these commands to avoid seeing this message:

  pperlbrew --notest install $self->{dist_name}
  pperlbrew --force install $self->{dist_name}

FAIL

}

1;


__END__

=head1 NAME

App::pperlbrew - Manage parallel installations of Perl 5, PetaPerl and PerlOnJava

=head1 SYNOPSIS

    pperlbrew init
    . "$HOME/perl5/pperlbrew/etc/bashrc"
    pperlbrew available jperl
    pperlbrew install jperl-5.44.1
    pperlbrew use jperl-5.44.1

=head1 DESCRIPTION

The L<pperlbrew> command installs interpreters into separate directories
and selects one for a shell. A CPAN installation runs the manager with
the Perl used to install the distribution. On Linux systems without Perl,
the shell installer supplies a private static PetaPerl runtime.

=head1 AUTHOR

PetaMem s.r.o. E<lt>info@petamem.comE<gt> (PETAMEM).
Based on App::perlbrew by Kang-min Liu and contributors.

=head1 LICENSE

MIT. See the accompanying LICENSE file.

=cut
