package ExtUtils::Configure;

use 5.008003;
use strict;
use warnings;

use Config ();
use Cwd ();
use Exporter ();
use ExtUtils::MakeMaker ();
use ExtUtils::MM ();
use File::Basename ();
use File::Find ();
use File::Path ();
use ExtUtils::Configure::Compiler ();
use ExtUtils::Configure::Probe ();
use ExtUtils::Configure::Provider ();
use ExtUtils::Configure::Rules ();

our $VERSION = '0.03';

our (@ISA, @EXPORT, @LADDER, %OWN, %MAKEMAKER, $TARFLAGS, %DIST, $WANTED, %STATE, %HOOKED,
    $CONFIG, $OS, $NO_COMPILER, $LIB);

BEGIN {
    @ISA      = ('Exporter');
    @EXPORT   = ('WriteMakefile');
    $TARFLAGS = '--format=ustar -c -v -f';
    $CONFIG   = \%Config::Config;
    $OS       = $^O;
    $LIB      = File::Basename::dirname(File::Basename::dirname(__FILE__));
    $LIB      = Cwd::abs_path($LIB) || $LIB;
    $NO_COMPILER = <<'SAID';
%s has C in it and no working C compiler was found (%s).

  Debian, Ubuntu    apt-get install build-essential
  RedHat, Fedora    dnf group install "Development Tools"
  macOS             xcode-select --install
  Windows           Strawberry Perl has one

Install a compiler and run this again.
SAID
    %DIST     = (COMPRESS => 'gzip -9f', SUFFIX => 'gz');
    %OWN      = map { $_ => 1 } qw(
        uses provides probes config_h objects headers fragments
        exports recommends tests
    );
    %MAKEMAKER = map { $_ => 1 } qw(
        blibdirs c_o cflags clean clean_subdirs const_cccmd const_config
        const_loadlibs constants depend dist dist_basics dist_ci dist_core
        dist_test distdir distmeta distsignature dlsyms dynamic dynamic_bs
        dynamic_lib force install installbin linkext macro makefile
        makemakerdflt manifypods metafile pasthru perldepend
        platform_constants pm_to_blib post_constants post_initialize
        postamble ppd processPL realclean realclean_subdirs selfdocument
        signature special_targets static static_lib staticmake subdirs test
        tool_autosplit tool_xsubpp tools_other top_targets xs_c xs_o
    );
    @LADDER = (
        [ '7.12',    \&_rung_xsmulti ],
        [ '6.68',    \&_rung_meta_spec ],
        [ '6.64',    \&_rung_test_requires ],
        [ '6.57_05', \&_rung_author ],
        [ '6.55_03', \&_rung_build_requires ],
        [ '6.52',    \&_rung_configure_requires ],
        [ '6.48',    \&_rung_min_perl ],
        [ '6.46',    \&_rung_meta_merge ],
        [ '6.31',    \&_rung_license ],
    );
}

sub VERSION {
    my ($class, @want) = @_;
    $WANTED = $want[0] if @want && defined $want[0] && $class eq __PACKAGE__;
    return $class->SUPER::VERSION(@want);
}

sub WriteMakefile {
    my $args = arguments(@_);
    _hook(MM->can('init_PM') ? 'init_PM' : 'init_dirscan', \&_init_pm);
    _hook('postamble', \&_postamble);
    return ExtUtils::MakeMaker::WriteMakefile(%$args);
}

sub _hook {
    my ($name, $ours) = @_;
    no strict 'refs';
    my $now    = defined &{"MY::$name"} ? \&{"MY::$name"} : undef;
    my $theirs = $HOOKED{$name} && $now && $now == $HOOKED{$name}[0] ? $HOOKED{$name}[1] : $now;
    my $super  = MM->can($name);
    my $wrap   = sub { return $ours->($theirs || $super, @_) };
    no warnings 'redefine';
    *{"MY::$name"} = $wrap;
    $HOOKED{$name} = [ $wrap, $theirs ];
    return;
}

sub _init_pm {
    my ($inner, $mm, @rest) = @_;
    $inner->($mm, @rest);
    my $pm = $mm->{PM} ||= {};
    for my $path (keys %$pm) {
        if ($path =~ /\.(?:o|obj|gcda|gcno|bs)\z/) {
            delete $pm->{$path};
        }
        elsif ($path =~ /\A(.*)\.c\z/ && -f "$1.xs") {
            delete $pm->{$path};
        }
    }
    %$pm = (%$pm, %{ $STATE{pm} || {} });
    return;
}

sub _postamble {
    my ($inner, $mm, @rest) = @_;
    my $text = '';
    if ($STATE{rules}) {
        $text .= ExtUtils::Configure::Rules::postamble($mm, $STATE{rules});
    }
    my $more = $STATE{own}{postamble};
    $more = $more->($mm) if ref $more eq 'CODE';
    $text .= "$more\n" if defined $more && !ref $more && length $more;
    my $theirs = $inner->($mm, @rest);
    $text .= $theirs if defined $theirs;
    return $text;
}

sub arguments {
    my (%args) = @_;
    die "ExtUtils::Configure: NAME is needed\n"
        unless defined $args{NAME} && length $args{NAME};
    my $own = _own(\%args);
    ExtUtils::Configure::Probe::check($own->{probes})
        if ref $own->{probes} eq 'ARRAY' && @{ $own->{probes} };
    %STATE = (
        name    => $args{NAME},
        own     => $own,
        clean   => [],
        answers => {},
    );
    _need_compiler(\%args);
    _uses(\%args);
    _probes(\%args);
    _rules(\%args);
    _exports(\%args);
    _provides(\%args);
    _defaults(\%args);
    _clean(\%args);
    _requires(\%args);
    return fold(\%args, $ExtUtils::MakeMaker::VERSION);
}

sub stop {
    my ($sentence) = @_;
    warn "$sentence\n";
    exit 0;
}

sub fold {
    my ($given, $version) = @_;
    my %args = %$given;
    for my $key (qw(PREREQ_PM META_MERGE)) {
        $args{$key} = { %{ $args{$key} } } if ref $args{$key} eq 'HASH';
    }
    for my $rung (@LADDER) {
        my ($floor, $code) = @$rung;
        $code->(\%args, $version) if _below($version, $floor);
    }
    return \%args;
}

sub _number {
    my ($version) = @_;
    $version = 0 unless defined $version && length $version;
    $version =~ tr/_//d;
    $version =~ s/[^0-9.].*\z//;
    return $version eq '' ? 0 : $version + 0;
}

sub _below {
    my ($have, $want) = @_;
    return _number($have) < _number($want);
}

sub _higher {
    my ($one, $two) = @_;
    return _below($one, $two) ? $two : $one;
}

sub _rung_xsmulti {
    my ($args, $version) = @_;
    return unless $args->{XSMULTI};
    stop("$args->{NAME} is built with XSMULTI, which needs ExtUtils::MakeMaker 7.12 "
        . "or later. This one is $version.");
    return;
}

sub _rung_meta_spec {
    my ($args) = @_;
    my $merge = $args->{META_MERGE};
    return unless ref $merge eq 'HASH' && ref $merge->{'meta-spec'} eq 'HASH';
    delete $args->{META_MERGE} if _number($merge->{'meta-spec'}{version}) >= 2;
    return;
}

sub _fold_into_prereq {
    my ($args, $key) = @_;
    my $from = delete $args->{$key};
    return unless ref $from eq 'HASH';
    my $into = $args->{PREREQ_PM} ||= {};
    for my $module (keys %$from) {
        $into->{$module} = exists $into->{$module}
            ? _higher($into->{$module}, $from->{$module})
            : $from->{$module};
    }
    return;
}

sub _rung_test_requires {
    my ($args) = @_;
    return _fold_into_prereq($args, 'TEST_REQUIRES');
}

sub _rung_author {
    my ($args) = @_;
    $args->{AUTHOR} = join ', ', @{ $args->{AUTHOR} } if ref $args->{AUTHOR} eq 'ARRAY';
    return;
}

sub _rung_build_requires {
    my ($args) = @_;
    return _fold_into_prereq($args, 'BUILD_REQUIRES');
}

sub _rung_configure_requires {
    my ($args) = @_;
    delete $args->{CONFIGURE_REQUIRES};
    return;
}

sub _rung_min_perl {
    my ($args) = @_;
    delete $args->{MIN_PERL_VERSION};
    return;
}

sub _rung_meta_merge {
    my ($args) = @_;
    delete $args->{META_MERGE};
    return;
}

sub _rung_license {
    my ($args) = @_;
    delete $args->{LICENSE};
    return;
}

sub answer {
    my ($class, $name) = @_;
    return $STATE{answers}{$name};
}

sub _joined {
    return join ' ', grep { defined && length } @_;
}

sub _globbed {
    my ($globs) = @_;
    my @patterns = ref $globs eq 'ARRAY' ? @$globs
                 : ref $globs eq 'HASH'  ? sort keys %$globs
                 : defined $globs        ? ($globs)
                 :                         ();
    my (%seen, @files);
    for my $pattern (@patterns) {
        my @found = glob $pattern;
        push @files, grep { -f $_ && !$seen{$_}++ } @found;
    }
    return sort @files;
}

sub _compiler {
    return $STATE{compiler} if $STATE{compiler};
    push @{ $STATE{clean} }, 'configure.log';
    $STATE{compiler} = ExtUtils::Configure::Compiler->new(
        config => $CONFIG,
        log    => 'configure.log',
        fresh  => 1,
    );
    return $STATE{compiler};
}

sub _compiled {
    my ($args) = @_;
    return 1 if ref $args->{XS} eq 'HASH' && %{ $args->{XS} };
    return 1 if ref $args->{C} eq 'ARRAY' && @{ $args->{C} };
    return 1 if defined $args->{OBJECT} && length $args->{OBJECT};
    my @objects = _globbed($STATE{own}{objects});
    return 1 if @objects;
    my @xs = glob '*.xs';
    return 1 if @xs;
    return 0 unless $args->{XSMULTI} && -d 'lib';
    my $found = 0;
    File::Find::find(sub { $found = 1 if /\.xs\z/ }, 'lib');
    return $found;
}

sub _need_compiler {
    my ($args) = @_;
    return unless _compiled($args);
    my $compiler = _compiler();
    return if $compiler->have_compiler;
    return stop(sprintf $NO_COMPILER, $args->{NAME}, $compiler->cc);
}

sub _add_libs {
    my ($args, @libs) = @_;
    return unless @libs;
    my $given = $args->{LIBS};
    my @sets = ref $given eq 'ARRAY' ? @$given : defined $given ? ($given) : ();
    @sets = ('') unless @sets;
    for my $set (@sets) {
        my %has = map { $_ => 1 } split ' ', $set;
        $set = _joined($set, grep { !$has{$_}++ } @libs);
    }
    $args->{LIBS} = \@sets;
    return;
}

sub _append_from_config {
    my ($args, $key, $config_key, $flags) = @_;
    return unless $flags && @$flags;
    my $base = defined $args->{$key} ? $args->{$key} : $CONFIG->{$config_key};
    $args->{$key} = _joined($base, @$flags);
    return;
}

sub _config_h {
    my $given = $STATE{own}{config_h};
    return unless defined $given;
    my %header = ref $given eq 'HASH' ? %$given : ref $given ? () : (file => $given);
    return unless defined $header{file} && length $header{file};
    $header{prefix} = '' unless defined $header{prefix};
    if (!defined $header{guard}) {
        ($header{guard} = uc $header{file}) =~ s/\A(?:INCLUDE|SRC)\///;
        $header{guard} =~ s/[^A-Z0-9]+/_/g;
    }
    return \%header;
}

sub _names {
    my ($args, @given) = @_;
    my %seen;
    my @names = grep { !$seen{$_}++ } @given;
    my $header = _config_h();
    if (!$header) {
        _append($args, 'DEFINE', map {"-D$_"} @names);
        return @names;
    }
    my $text = "/* Written by ExtUtils::Configure when Makefile.PL ran. */\n"
             . "#ifndef $header->{guard}\n#define $header->{guard}\n";
    my @written;
    for my $name (@names) {
        my ($word, $value) = split /=/, $name, 2;
        $value = 1 unless defined $value;
        push @written, $header->{prefix} . $word;
        $text .= "#define $written[-1] $value\n";
    }
    $text .= "#endif\n";
    File::Path::mkpath(File::Basename::dirname($header->{file}));
    open my $fh, '>', $header->{file} or die "cannot write $header->{file}: $!";
    print {$fh} $text;
    close $fh or die "cannot close $header->{file}: $!";
    push @{ $STATE{clean} }, $header->{file};
    return @written;
}

sub _unread {
    my (@names) = @_;
    return unless @names;
    my $header = _config_h();
    my %left = map { (split /=/, $_, 2)[0] => 1 } @names;
    File::Find::find({
        no_chdir => 1,
        wanted   => sub {
            if (-d $_ && $_ =~ m{(?:\A|/)(?:blib|\.git)\z}) {
                $File::Find::prune = 1;
                return;
            }
            return unless %left && /\.(?:c|h|xs|xsh)\z/ && -f $_;
            (my $path = $_) =~ s{\A\./}{};
            return if $header && $path eq $header->{file};
            open my $fh, '<', $_ or return;
            local $/;
            my $text = <$fh>;
            close $fh;
            for my $name (keys %left) {
                delete $left{$name} if $text =~ /\b\Q$name\E\b/;
            }
        },
    }, '.');
    return unless %left;
    my @unread = sort keys %left;
    print "ExtUtils::Configure: set by a probe and read by no source: @unread\n";
    $STATE{unread} = \@unread;
    return;
}

sub _probes {
    my ($args) = @_;
    my $probes = $STATE{own}{probes};
    my (@names, @inc, @libs, %to);
    if (ref $probes eq 'ARRAY' && @$probes) {
        my $got = ExtUtils::Configure::Probe::run(
            $probes,
            compiler => _compiler(),
            os       => $OS,
            answers  => $STATE{answers},
        );
        for my $answer (@{ $got->{order} }) {
            push @names, $answer->{define}
                if defined $answer->{define} && length $answer->{define};
            push @inc, $answer->{cflags};
            push @libs, split ' ', $answer->{libs};
            next unless $answer->{found} && defined $answer->{flag};
            push @{ $to{$_} }, $answer->{flag} for @{ $answer->{to} };
        }
    }
    my @written = _names($args, @names);
    _append($args, 'INC', @inc);
    my %seen;
    _add_libs($args, grep { !$seen{$_}++ } @libs);
    _append($args, 'DEFINE', @{ $to{DEFINE} || [] });
    _append_from_config($args, 'CCFLAGS',   'ccflags',   $to{CCFLAGS});
    _append_from_config($args, 'OPTIMIZE',  'optimize',  $to{OPTIMIZE});
    _append_from_config($args, 'LDDLFLAGS', 'lddlflags', $to{link});
    _unread(@written);
    return;
}

sub provider {
    my ($class, $name, %given) = @_;
    return ExtUtils::Configure::Provider::find($name, inc => \@INC, %given);
}

sub flags {
    my ($class, @names) = @_;
    my ($found, $problems) = ExtUtils::Configure::Provider::resolve(
        [ map { { name => $_ } } @names ], inc => \@INC);
    die ExtUtils::Configure::Provider::sentence('This build', $problems->[0]) . "\n" if @$problems;
    my %flags = ExtUtils::Configure::Provider::flags($found, os => $OS, config => $CONFIG, inc => \@INC);
    my %given = (INC => $flags{INC}, LIBS => $flags{LIBS});
    $given{LDFROM} = _joined('$(OBJECT)', @{ $flags{link} }) if @{ $flags{link} };
    $given{link}   = $flags{link};
    return %given;
}

sub _uses_list {
    my $given = $STATE{own}{uses};
    my @uses = ref $given eq 'HASH'  ? map { { name => $_, version => $given->{$_} } } sort keys %$given
             : ref $given eq 'ARRAY' ? map { ref $_ eq 'HASH' ? { %$_ } : { name => $_ } } @$given
             : defined $given        ? ({ name => $given })
             :                         ();
    for my $entry (@uses) {
        die "ExtUtils::Configure: an entry under uses has no name\n"
            unless defined $entry->{name} && length $entry->{name};
    }
    return @uses;
}

sub _uses {
    my ($args) = @_;
    my @uses = _uses_list();
    $STATE{uses} = \@uses;
    return unless @uses;
    my ($found, $problems) = ExtUtils::Configure::Provider::resolve(\@uses, inc => \@INC);
    for my $problem (@$problems) {
        if ($problem->{optional} && !defined $problem->{for}) {
            $STATE{answers}{ $problem->{name} }
                = { name => $problem->{name}, found => 0, why => $problem->{kind} };
            next;
        }
        stop(ExtUtils::Configure::Provider::sentence($args->{NAME}, $problem));
    }
    $STATE{providers} = $found;
    my %direct = map { $_->{name} => $_ } @uses;
    for my $provider (@$found) {
        next unless $direct{ $provider->{name} };
        $STATE{answers}{ $provider->{name} } = { %$provider, found => 1, why => 'ok' };
    }
    my %flags = ExtUtils::Configure::Provider::flags($found, os => $OS, config => $CONFIG, inc => \@INC);
    _append($args, 'INC', $flags{INC});
    _add_libs($args, split ' ', $flags{LIBS});
    $args->{LDFROM} = _joined(defined $args->{LDFROM} ? $args->{LDFROM} : '$(OBJECT)', @{ $flags{link} })
        if @{ $flags{link} };
    if ($flags{undefined}) {
        my %dynamic = ref $args->{dynamic_lib} eq 'HASH' ? %{ $args->{dynamic_lib} } : ();
        $dynamic{OTHERLDFLAGS} = _joined($dynamic{OTHERLDFLAGS}, '-Wl,--allow-shlib-undefined');
        $args->{dynamic_lib} = \%dynamic;
    }
    my %configure = ref $args->{CONFIGURE_REQUIRES} eq 'HASH' ? %{ $args->{CONFIGURE_REQUIRES} } : ();
    my %runtime   = ref $args->{PREREQ_PM} eq 'HASH' ? %{ $args->{PREREQ_PM} } : ();
    for my $entry (grep { !$_->{optional} } @uses) {
        my $floor = defined $entry->{version} && length $entry->{version} ? $entry->{version} : '0';
        _require_at_least(\%configure, $entry->{name}, $floor);
        _require_at_least(\%runtime, $entry->{name}, $floor)
            unless exists $entry->{runtime} && !$entry->{runtime};
    }
    $args->{CONFIGURE_REQUIRES} = \%configure;
    $args->{PREREQ_PM}          = \%runtime;
    return;
}

sub _exports {
    my ($args) = @_;
    my $given = $STATE{own}{exports};
    my %exports = ref $given eq 'HASH'       ? %$given
                : ref $given eq 'ARRAY'      ? (@$given ? (names => $given) : ())
                : !defined $given            ? ()
                : $given eq 'all'            ? (all => 1)
                : length $given              ? (file => $given)
                :                              ();
    return unless %exports;
    $STATE{exports} = 1;
    my @names = ref $exports{names} eq 'ARRAY' ? @{ $exports{names} } : ();
    if (defined $exports{file}) {
        open my $fh, '<', $exports{file}
            or die "ExtUtils::Configure: exports names the file '$exports{file}': $!\n";
        my @lines = <$fh>;
        close $fh;
        s/\A\s+|\s+\z//g for @lines;
        push @names, grep { length && !/\A#/ } @lines;
    }
    if (@names) {
        $args->{FUNCLIST} = \@names;
        $args->{DL_FUNCS} = { $args->{NAME} => [] } unless ref $args->{DL_FUNCS} eq 'HASH';
    }
    return unless ExtUtils::Configure::Probe::_os_matches({ os => $OS }, { os => $exports{os} });
    my @parts = split /::/, $args->{NAME};
    my @flags;
    if ($ExtUtils::Configure::Provider::GNU_LD{$OS}) {
        push @flags, '-Wl,--export-dynamic' if $exports{all};
        push @flags, "-Wl,-soname,$parts[-1].so" if $exports{soname};
    }
    elsif ($OS =~ /\A(?:MSWin32|cygwin|msys)\z/ && $CONFIG->{gccversion}) {
        push @flags, '-Wl,--export-all-symbols' if $exports{all};
        push @flags, '-Wl,--out-implib=blib/arch/auto/' . join('/', @parts) . "/lib$parts[-1].dll.a"
            if $exports{implib};
    }
    _append_from_config($args, 'LDDLFLAGS', 'lddlflags', \@flags);
    return;
}

sub _provides {
    my ($args) = @_;
    my $given = $STATE{own}{provides};
    my %provides = ref $given eq 'HASH' ? %$given : (headers => $given);
    my @patterns = ref $provides{headers} eq 'ARRAY' ? @{ $provides{headers} }
                 : defined $provides{headers}        ? ($provides{headers})
                 :                                     ();
    my @headers;
    for my $pattern (@patterns) {
        my @found = _globbed($pattern);
        die "ExtUtils::Configure: provides names '$pattern', which is not there\n" unless @found;
        push @headers, @found;
    }
    return unless @headers || $provides{link} || $STATE{exports};
    my (%base, %pm);
    for my $header (@headers) {
        my $name = File::Basename::basename($header);
        die "ExtUtils::Configure: provides has two headers named $name, $base{$name} and $header, "
          . "and both would be installed as one file\n"
            if exists $base{$name} && $base{$name} ne $header;
        $base{$name} = $header;
        $pm{$header} = '$(INST_ARCHLIB)/$(FULLEXT)/Install/' . $name;
    }
    my $version = defined $args->{VERSION}      ? $args->{VERSION}
                : defined $args->{VERSION_FROM} ? MM->parse_version($args->{VERSION_FROM})
                :                                 0;
    my %requires;
    for my $entry (@{ $STATE{uses} || [] }) {
        next if $entry->{private};
        next if $entry->{optional} && !($STATE{answers}{ $entry->{name} } || {})->{found};
        $requires{ $entry->{name} } = $entry->{version};
    }
    my $record = 'Install/' . $ExtUtils::Configure::Provider::RECORD;
    ExtUtils::Configure::Provider::write_record(
        $record,
        name     => $args->{NAME},
        version  => $version,
        headers  => [ sort keys %base ],
        requires => \%requires,
        link     => $provides{link} || $STATE{exports} ? 1 : 0,
        libs     => $provides{libs},
    );
    $pm{$record} = '$(INST_ARCHLIB)/$(FULLEXT)/Install/' . $ExtUtils::Configure::Provider::RECORD;
    $STATE{pm} = \%pm;
    push @{ $STATE{clean} }, $record;
    return;
}

sub _rules {
    my ($args) = @_;
    my $own = $STATE{own};
    my $plan = ExtUtils::Configure::Rules::plan(
        args     => $args,
        own      => $own,
        compiled => _compiled($args),
        config   => $CONFIG,
        lib      => $LIB,
    );
    $STATE{rules} = $plan;
    my %depend = ref $args->{depend} eq 'HASH' ? %{ $args->{depend} } : ();
    for my $target (keys %{ $plan->{depend} }) {
        $depend{$target} = _joined($plan->{depend}{$target}, $depend{$target});
    }
    $args->{depend} = \%depend if %depend;
    $args->{OBJECT} = $plan->{object_list} if defined $plan->{object_list};
    if (%{ $plan->{macro} }) {
        $args->{macro} = { (ref $args->{macro} eq 'HASH' ? %{ $args->{macro} } : ()), %{ $plan->{macro} } };
    }
    push @{ $STATE{clean} }, @{ $plan->{clean} };
    my $tests = $own->{tests};
    if (defined $tests && !ref $tests && $tests eq 'recursive') {
        my %test = ref $args->{test} eq 'HASH' ? %{ $args->{test} } : ();
        $test{TESTS} = 't/*.t t/*/*.t' unless defined $test{TESTS};
        $args->{test} = \%test;
    }
    my $meta = ExtUtils::Configure::Rules::recommends($own->{recommends}, $args->{META_MERGE});
    $args->{META_MERGE} = $meta if defined $meta;
    return;
}

sub _own {
    my ($args) = @_;
    my %own;
    for my $key (sort keys %$args) {
        next unless $key =~ /\A[a-z]/;
        if ($OWN{$key}) {
            $own{$key} = delete $args->{$key};
        }
        elsif ($key eq 'postamble' && ref $args->{$key} ne 'HASH') {
            $own{$key} = delete $args->{$key};
        }
        elsif (!$MAKEMAKER{$key} && !$ExtUtils::MakeMaker::Recognized_Att_Keys{$key}) {
            die "ExtUtils::Configure: '$key' is not a key of ExtUtils::Configure "
              . "or of ExtUtils::MakeMaker\n";
        }
    }
    return \%own;
}

sub _dist_name {
    my ($args) = @_;
    return $args->{DISTNAME} if defined $args->{DISTNAME};
    (my $dist = $args->{NAME}) =~ s/::/-/g;
    return $dist;
}

sub _append {
    my ($args, $key, @more) = @_;
    my $text = join ' ', grep { defined && length } @more;
    return unless length $text;
    $args->{$key} = defined $args->{$key} && length $args->{$key}
        ? "$args->{$key} $text"
        : $text;
    return;
}

sub _defaults {
    my ($args) = @_;
    $args->{ABSTRACT_FROM} = $args->{VERSION_FROM}
        if defined $args->{VERSION_FROM}
        && !defined $args->{ABSTRACT}
        && !defined $args->{ABSTRACT_FROM};
    my %macro = ref $args->{macro} eq 'HASH' ? %{ $args->{macro} } : ();
    $macro{TARFLAGS} = $TARFLAGS;
    $args->{macro} = \%macro;
    $args->{dist} = { %DIST } unless ref $args->{dist} eq 'HASH';
    return;
}

sub _clean {
    my ($args) = @_;
    my $given = ref $args->{clean} eq 'HASH' ? $args->{clean}{FILES} : undef;
    my @files = ref $given eq 'ARRAY' ? @$given
              : defined $given        ? split(' ', $given)
              :                         ();
    my $dist    = _dist_name($args);
    my $tarball = "$dist-0.01.tar.gz";
    for my $file (@files) {
        my $pattern = quotemeta $file;
        $pattern =~ s/\\\*/.*/g;
        $pattern =~ s/\\\?/./g;
        die "ExtUtils::Configure: clean FILES '$file' would delete the dist's own "
          . "tarball, $dist-<version>.tar.gz\n"
            if $tarball =~ /\A$pattern\z/;
    }
    my %seen;
    my @all = grep { !$seen{$_}++ } @files, @{ $STATE{clean} };
    return unless @all || ref $args->{clean} eq 'HASH';
    my %clean = ref $args->{clean} eq 'HASH' ? %{ $args->{clean} } : ();
    $clean{FILES} = join ' ', @all;
    $args->{clean} = \%clean;
    return;
}

sub _require_at_least {
    my ($into, $module, $floor) = @_;
    $into->{$module} = exists $into->{$module}
        ? _higher($into->{$module}, $floor)
        : $floor;
    return;
}

sub _requires {
    my ($args) = @_;
    my %configure = ref $args->{CONFIGURE_REQUIRES} eq 'HASH'
        ? %{ $args->{CONFIGURE_REQUIRES} }
        : ();
    _require_at_least(\%configure, 'ExtUtils::MakeMaker', $args->{XSMULTI} ? '7.12' : '0');
    _require_at_least(\%configure, __PACKAGE__, defined $WANTED ? "$WANTED" : '0')
        unless $args->{NAME} eq __PACKAGE__;
    $args->{CONFIGURE_REQUIRES} = \%configure;
    return;
}

1;

__END__

=head1 NAME

ExtUtils::Configure - configure Makefiles

=head1 VERSION

Version 0.03

=head1 SYNOPSIS

A distribution of Perl modules:

    use ExtUtils::Configure 0.02;

    WriteMakefile(
        NAME             => 'Some::Module',
        AUTHOR           => 'A. Author <author@example.com>',
        VERSION_FROM     => 'lib/Some/Module.pm',
        LICENSE          => 'artistic_2',
        MIN_PERL_VERSION => '5.008003',
        TEST_REQUIRES    => { 'Test::More' => '0.88' },
    );

A distribution with C in it, that uses a header another distribution gives,
gives one of its own and asks the machine two questions:

    use ExtUtils::Configure 0.02;

    my $clock = <<'C';
    #include <time.h>
    int main(void) {
        struct timespec now;
        return clock_gettime(CLOCK_MONOTONIC, &now) == 0 ? 0 : 1;
    }
    C

    WriteMakefile(
        NAME         => 'Some::Module',
        AUTHOR       => 'A. Author <author@example.com>',
        VERSION_FROM => 'lib/Some/Module.pm',
        LICENSE      => 'artistic_2',
        INC          => '-Iinclude',
        uses         => { 'Other::Module' => '0.07' },
        provides     => ['include/some_abi.h'],
        probes       => [
            { name => 'zlib', lib => 'zlib', libs => '-lz', define => 'SOME_HAVE_ZLIB' },
            { name => 'clock', code => $clock, depth => 'run', try => [ '', '-lrt' ],
              define => 'SOME_HAVE_MONOTONIC' },
        ],
    );

=head1 DESCRIPTION

ExtUtils::Configure writes a Makefile through L<ExtUtils::MakeMaker> from one
call. The call states what the distribution is, what it uses, what it gives
to others and what it needs to find out about the machine.

It needs perl 5.8.3 and the modules that come with perl.

A key in capitals is MakeMaker's and is handed on as it is. So are MakeMaker's
own keys in lower case: C<macro>, C<depend>, C<clean>, C<realclean>, C<dist>,
C<test>, C<dynamic_lib> and the rest. The keys under L</KEYS> are this
module's. Any other key in lower case stops the call and is named.

=head1 WHAT EVERY CALL DOES

=over 4

=item *

Folds away the keys an older MakeMaker does not know. Below 6.64
C<TEST_REQUIRES> goes into C<PREREQ_PM>. Below 6.57_05 an C<AUTHOR> list is
joined into one string. Below 6.55_03 C<BUILD_REQUIRES> goes into
C<PREREQ_PM>. C<CONFIGURE_REQUIRES> is taken out below 6.52,
C<MIN_PERL_VERSION> below 6.48, C<META_MERGE> below 6.46 and C<LICENSE> below
6.31. A C<META_MERGE> that says C<meta-spec> version 2 is taken out below
6.68. C<XSMULTI> needs 7.12, and below it the configure ends with a sentence
that says so.

=item *

Sets C<TARFLAGS> to C<--format=ustar -c -v -f> beside whatever C<macro>
holds, so C<make dist> writes a tarball every tar reads. Sets C<dist> to gzip
where the call gives none.

=item *

Adds what it wrote to the C<clean> list. A C<clean> entry that would match
the distribution's own tarball, such as C<Some-Module-*>, stops the call.

=item *

Sets C<ABSTRACT_FROM> to the value of C<VERSION_FROM> where the call gives
neither C<ABSTRACT> nor C<ABSTRACT_FROM>.

=item *

Asks for itself in C<CONFIGURE_REQUIRES> at the version on the C<use> line,
and for MakeMaker at 7.12 where C<XSMULTI> is set.

=item *

In a distribution with C in it, builds an empty program first. Where that
fails the configure ends with one sentence, how a compiler is installed, and
an exit status of 0.

=item *

Makes every object depend on every header, and the C<.c> file made from the
C<.xs> depend on every file the C<.xs> includes. See C<headers> and
C<fragments>.

=item *

Makes C<make> stop with one line when the version in C<VERSION_FROM>, or the
list of files those rules were written from, is no longer what the Makefile
holds. The line says to run C<perl Makefile.PL>. For a source that is gone, a
C<make> that looks for its sources first stops with a sentence of its own that
names the file.

=item *

Keeps C<.o>, C<.obj>, C<.bs>, C<.gcda> and C<.gcno> files, and a C<.c> made
from an C<.xs> beside it, out of what is installed from C<lib/>.

=back

=head1 KEYS

=head2 uses

The distributions whose headers this one compiles against. A hash of module
name to the lowest version that will do:

    uses => { 'Shared::Arena' => '0.16', 'Frozen' => '0.07' },

or a list of hashes where more is to be said:

    uses => [
        { name => 'Hyperman', version => '0.64', header => 'hm_abi.h',
          sibling => '../Hyperman/include/hyperman' },
        { name => 'Fetch', optional => 1 },
    ],

=over 4

=item name

The provider's module name.

=item version

The lowest version that will do.

=item header

A header that must be there. Name it, and a provider too old to have it is
found when the Makefile is written and not when the compiler runs.

=item sibling

Where the provider's headers are in a checkout beside this one, where that
is not C<Dist-Name/include> or C<Dist-Name/include/lastword>.

=item optional

True where the distribution builds without this provider. The answer is kept
under the provider's name, see L</answer>.

=item runtime

False where the provider is needed to build and not to run. It is then left
out of C<PREREQ_PM>.

=item private

True where a consumer of this distribution does not need this provider's
headers. It is then left out of the record this distribution writes.

=back

Each provider is looked for in three places in turn: a checkout beside this
one, an installed record written by this module, and an installed
C<Install/Files.pm> written by L<ExtUtils::Depends>. A checkout is looked for
one, two and three directories up, so it is found from inside a C<make
distdir> directory too, and its path is made absolute.

What a provider requires is found the same way.

C<INC> gains a C<-I> for each directory, after what the call gave, with
checkouts first. C<LIBS> gains what a provider's record lists.
C<CONFIGURE_REQUIRES> and C<PREREQ_PM> gain each provider that is not
optional, at its version.

Where a provider is not found, is older than its version or does not have
its header, the configure ends with a sentence that names it and an exit
status of 0.

=head2 provides

The headers this distribution gives to others:

    provides => ['include/some_abi.h'],

A name may be a glob. As a hash it takes C<headers>, C<libs> for C<-l> names
a consumer adds to its link, and C<link>, true where a consumer links against
this distribution's library.

Each header is installed, by its base name, into C<Install/> under the
module's own directory in the architecture library:
C<Some/Module/Install/some_abi.h> for C<Some::Module>. A record is written
beside it, C<Install/Configure.txt>. See L</THE RECORD>.

The headers and the record are added to what MakeMaker's own scan of C<lib/>
found. Nothing it found is replaced.

=head2 probes

A list of questions to ask the machine, in order. See L</PROBES>.

=head2 config_h

A header to write the answers into:

    config_h => 'include/some/config.h',

Each name a probe set becomes C<#define NAME 1> under an include guard, and
C<DEFINE> is left alone. Without this key each name is a C<-D> flag in
C<DEFINE>. As a hash it takes C<file>, a C<prefix> written before each name,
and a C<guard>.

The header is written on every run, with or without probes, and is in the
C<clean> list.

=head2 objects

C sources that are not at the top of the distribution:

    objects => ['src/*.c'],

Each gets an object beside its source, a place in C<OBJECT>, a rule that
depends on every header, and a line in the C<clean> list. The command is the
one MakeMaker itself writes for a C<.c> file.

As a hash, each glob has options:

    objects => {
        'src/*.c'    => { perl => 0 },
        'simd/avx.c' => { perl => 0, ccflags => '-mavx2' },
    },

C<perl =E<gt> 0> is for a source that never includes F<perl.h>. It is built by
the compiler with the distribution's C<INC> and C<DEFINE> and its own
C<ccflags>. This is how one object is given a flag that must not reach a
file that includes F<perl.h>.

=head2 headers

Globs for the files every object depends on. Without it they are
C<include/*.h>, C<include/*/*.h>, C<include/*.c>, C<include/*/*.c> and
C<*.h>, where there are any.

=head2 fragments

Globs for the files the C<.xs> includes. Without it they are C<xs/*.xs>,
C<xs/*.xsh> and C<xs/*.h>.

A C<depend> in the call is kept. Where it names a target these rules also
name, the target depends on both lists.

=head2 exports

For a distribution whose C functions other distributions call by name:

    exports => 'all',

C<all> adds C<-Wl,--export-dynamic> to the link under GNU ld and
C<-Wl,--export-all-symbols> under gcc on Windows. A list of names, or the
path of a file with one name a line, becomes C<FUNCLIST> and C<DL_FUNCS>.

As a hash it takes C<all>, C<names>, C<file>, C<soname> to give the library
a soname under GNU ld, C<implib> to write an import library under gcc on
Windows, and C<os> to say where the link flags are written, as a probe's
C<os> does.

The record then says a consumer links. A consumer is given
C<-Wl,--allow-shlib-undefined> under GNU ld. On Windows, Cygwin and Android
it is given the provider's library after its own objects in C<LDFROM>.

=head2 recommends

Modules the distribution works better with:

    recommends => { 'Term::ReadKey' => '0' },

They are written into the META files as runtime recommends. A hash of
C<runtime> and C<test> writes each under its own phase.

=head2 tests

C<recursive> runs C<t/*.t> and C<t/*/*.t>.

=head2 postamble

Makefile text added after the module's own rules, or a code reference that is
handed the MakeMaker object and returns the text. A C<MY::postamble> in the
Makefile.PL is called too, and its text comes last. A hash under this key is
MakeMaker's and is handed on.

=head1 PROBES

A probe is a hash with a C<name> and one kind. Names are not repeated in a
call.

=head2 Kinds

=over 4

=item code

The source of a whole C program. The answer is yes where it builds.

    { name => 'atomics', code => $source, absent => 'SOME_NO_ATOMICS' }

=item header

A header, or a list of them. The answer is yes where a program that includes
them compiles.

    { name => 'sys_random', header => 'sys/random.h', define => 'SOME_HAVE_SYS_RANDOM_H' }

=item function

A function. The answer is yes where a program that refers to it links.
C<headers> lists what to include and C<args> gives arguments to call it with.

    { name => 'getentropy', function => 'getentropy', headers => ['unistd.h'],
      define => 'SOME_HAVE_GETENTROPY' }

=item member

A struct and a member of it. C<headers> lists what to include.

    { name => 'mtim', member => [ 'struct stat', 'st_mtim.tv_nsec' ],
      headers => [ 'sys/types.h', 'sys/stat.h' ], define => 'SOME_STAT_MTIM' }

=item flag

A compiler flag. The answer is yes where an empty program compiles with it
and C<-Werror>. C<to> says where a flag that is taken goes.

    { name => 'quiet', flag => '-Wno-compound-token-split-by-macro' }

=item lib

A library, by the name C<pkg-config> knows it. C<libs> is the plain link
line. See L</A library>.

    { name => 'openssl', lib => 'openssl', libs => '-lssl -lcrypto',
      define => 'SOME_HAVE_OPENSSL', hint => 'install libssl-dev' }

=item first

A list of probes. The answer is that of the first to say yes, and its
C<define> is the name set. Keys given beside C<first> hold for each.

    { name => 'sendfile', first => [
        { code => $linux,   define => 'SOME_SENDFILE_LINUX' },
        { code => $freebsd, define => 'SOME_SENDFILE_FREEBSD' },
    ] }

=item sub

A code reference, handed a hash of every answer so far. It returns false, or
true, or a hash that becomes its answer.

=back

=head2 Other keys of a probe

=over 4

=item name

What the probe is called on the screen, in the log and in L</answer>.

=item depth

How far a source is taken. C<compile> makes an object. C<link> makes a
program. C<run> makes a program and runs it, and yes is an exit status of 0.
C<shared> makes an object with the flags and then links it as a shared
object without them.

C<code>, C<function> and C<lib> are taken to C<link> where nothing is said.
C<header>, C<member> and C<flag> are taken to C<compile>.

=item as

C<c> builds with the compiler and nothing else. C<perl> adds perl's own
flags, its F<CORE> directory and its libraries, which is how the
distribution's own C is built. C<c> where nothing is said.

=item try

A ladder of flags and libraries. Each is tried in turn and the first that
passes is kept. A library on it goes to C<LIBS>.

    { name => 'shm_open', code => $source, try => [ '', '-lrt' ] }

=item needs

Earlier probes by name. Where one of them said no, this one says no and is
not run. Their flags and libraries are used to build this one.

=item with

Earlier probes by name whose flags and libraries are used, whatever they
answered.

=item cflags

=item libs

Flags and libraries used on every rung. For a C<lib> probe C<libs> is the
plain link line.

=item define

A name set where the answer is yes.

=item absent

A name set where the answer is no.

A name may carry a value, as C<SOME_LEVEL=2>.

=item to

Where a flag goes when it is taken: C<CCFLAGS>, C<OPTIMIZE>, C<DEFINE>,
C<link>, or a list of them. C<CCFLAGS> where nothing is said. With C<link>
among them a C<shared> probe links with the flag too.

=item os

Where the probe runs: a system name as C<$^O> has it, C<!name> for
everywhere but there, or a list. Elsewhere the answer is no, no name is set
and nothing is printed.

=item off

The name of an environment variable. Where it is set and true the answer is
no and nothing is run.

=item required

True where the distribution cannot be built without a yes. A no then ends
the configure with C<OS unsupported:>, the probe's C<no> sentence, its
C<hint>, and an exit status of 0.

=item yes

=item no

=item hint

Sentences printed under the probe's line. C<hint> is printed with a no.

=item headers

=item args

For C<function> and C<member>, see above.

=item prefixes

For C<lib>, see below.

=back

=head2 A library

A C<lib> probe looks in three places in turn. First C<pkg-config>, or the
program named by the C<PKG_CONFIG> environment variable. Then the plain
C<libs>. Then each directory under C<prefixes> that has an F<include>
directory, as C<-Iprefix/include -Lprefix/lib>.

C<prefixes> is a list of directories. A C<%s> in one stands for each name
under C<lib>. Where it is not given the list is F</opt/homebrew/opt/%s>,
F</opt/homebrew>, F</usr/local/opt/%s>, F</usr/local> and F</opt/local>.

A place is believed where the probe's C<code> builds with what it gave. With
no C<code> an empty program is linked against it. A library C<pkg-config>
knows and the linker cannot use is passed over and the next place is tried.

=head2 Where answers go

Names go to C<DEFINE>, or to the header under C<config_h>. Flags a probe
found a need for go to C<INC> and libraries to C<LIBS>, each once. A flag
that was taken goes where C<to> says. What the call gave for any of these
keys is kept and comes first.

After the last probe each name is looked for in the distribution's C<.c>,
C<.h>, C<.xs> and C<.xsh> files. Names that no file reads are printed.

=head2 The screen and the log

Each probe prints one line:

    probe atfork .................. yes (-lpthread)
    probe zlib .................... no (off: SOME_NO_ZLIB)

F<configure.log> holds every command as it was run, each source, all that
the compiler and the program wrote, each exit status and each answer. It is
written new on every run and is in the C<clean> list.

=head2 Under cl

Objects and programs are named with C<-Fo> and C<-Fe>. Output that holds
C<D9002> or C<C4013> is a no at any exit status. A C<flag> that begins
C<-f>, C<-m> or C<-W> is a no and is not run. A C<flag> at depth C<shared>
is a no on Windows and Cygwin under any compiler.

=head1 THE RECORD

A provider installs F<Install/Configure.txt> beside its headers. It is plain
text and is read, never run:

    ExtUtils::Configure 1
    name Shared::Arena
    version 0.17
    header sa_abi.h
    requires Frozen 0.07
    link 0
    libs

It holds no path. A reader takes the directory from where the file is. A key
a reader does not know is passed over. A format number above the one a
reader knows stops it with a sentence that asks for a newer
ExtUtils::Configure.

A distribution's F<MANIFEST.SKIP> should hold C<^Install/> and
C<^configure\.log$>.

=head1 FUNCTIONS

=head2 WriteMakefile

    WriteMakefile(%args);

Exported. Does all of the above and calls MakeMaker's C<WriteMakefile>.

=head2 arguments

    my $args = ExtUtils::Configure::arguments(%args);

Does all of the above but the last step, and returns the arguments MakeMaker
would be handed. Probes are run and files are written.

=head2 answer

    my $answer = ExtUtils::Configure->answer('zlib');

The answer of a probe, or of a provider under C<uses>, after the call. A
hash with C<found>, C<why> (C<ok>, C<failed>, C<os>, C<off> or C<needs>),
C<rung>, C<cflags>, C<libs>, C<define> and, for a library, C<place>.

=head2 provider

    my $provider = ExtUtils::Configure->provider('Shared::Arena');

Where a provider is and what it gives: C<name>, C<version>, C<dir>,
C<dirs>, C<headers>, C<requires>, C<link>, C<libs> and C<from>, which is
C<sibling>, C<record> or C<files>. Nothing where it is not found. A test
that compiles against a provider can call this.

=head2 flags

    my %flags = ExtUtils::Configure->flags('Shared::Arena', 'Frozen');

C<INC>, C<LIBS> and, where a library is linked, C<LDFROM>, as a consumer of
those providers is given them. C<link> is the list of libraries alone. Dies
where a provider is not found.

=head2 fold

    my $folded = ExtUtils::Configure::fold(\%args, $makemaker_version);

The arguments as a MakeMaker of that version takes them.

=head2 stop

    ExtUtils::Configure::stop($sentence);

Prints the sentence and exits with status 0. A configure that ends this way
wrote no Makefile, which a CPAN client reads as a machine the distribution
does not build on.

=head2 VERSION

The usual C<VERSION> method. It also keeps the version a C<use> line asked
for.

=head1 ENVIRONMENT

=over 4

=item EXTUTILS_CONFIGURE_WITHOUT

Probe names, with commas or spaces between them. Each answers no and is not
run. With every probe of a distribution named here, the build is the one a
machine with none of those things gets.

=item PKG_CONFIG

The program a C<lib> probe runs in place of C<pkg-config>.

=back

A probe's own C<off> names one more.

=head1 SEE ALSO

L<ExtUtils::MakeMaker>, L<ExtUtils::Configure::Probe>,
L<ExtUtils::Configure::Compiler>, L<ExtUtils::Configure::Provider>,
L<ExtUtils::Configure::Rules>.

=head1 AUTHOR

LNATION <email@lnation.org>

=head1 BUGS

Please report any bugs or feature requests to C<bug-extutils-configure at
rt.cpan.org>, or through the web interface at
L<https://rt.cpan.org/NoAuth/ReportBug.html?Queue=ExtUtils-Configure>.

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
