use v5.40;
use experimental qw[class builtin];
#
class Xeno::Recipe::Context v0.0.3 {
    use Config qw[%Config];
    use File::Basename;
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Spec;
    use Xeno::Util;
    #
    field $abi              : param : reader;
    field $host_abi         : param : reader = undef;
    field $version          : param : reader = undef;
    field $source           : param : reader = undef;
    field $xenofile         : param : reader = undef;
    field $options          : param = {};
    field $explicit_options : param = {};
    field $env              : param = undef;
    field $cmd_runner       : param : reader = undef;
    field $deps             : param = [];
    field $tools            : param = [];
    field $requires         = [];
    field $requires_tool    = [];
    field $recommends       = [];
    field $conflicts        = [];
    field $private_deps     = {};
    field $cflags           = [];
    field $cxxflags         = [];
    field $defines          = [];
    field $ldflags          = [];
    field $frameworks       = [];
    field $libs             = [];
    field $syslinks         = [];
    field $include_dirs     = [];
    field $linkdirs         = [];
    field $rpathdirs        = [];
    field $policies         = {};
    field $changed_opts     = {};
    field $receipt_env      = {};
    field $pathenvs         = {};
    field $link_groups      = [];
    field $source_urls      = [];
    field $source_vers      = [];
    field $source_dir_ov    = undef;
    field $_source_hook_ran = false;
    field $_probe_dir       = undef;
    #
    ADJUST {
        $host_abi //= Xeno::ABI->host_abi;
        die "Context 'abi' must be a Xeno::ABI\n"             unless $abi isa Xeno::ABI;
        die "Context 'host_abi' must be a Xeno::ABI\n"        unless $host_abi isa Xeno::ABI;
        die "Context 'options' must be a HASH ref\n"          unless ref($options) eq 'HASH';
        die "Context 'explicit_options' must be a HASH ref\n" unless ref($explicit_options) eq 'HASH';
        $env //= \%ENV;
        die "Context 'env' must be a HASH ref\n" unless ref($env) eq 'HASH';
        $options          = { $options->%* };
        $explicit_options = { $explicit_options->%* };
        $env              = { $env->%* };
        $deps             = [ $deps->@* ];
        $tools            = [ $tools->@* ];
    }
    method name ()      { defined($xenofile) ? $xenofile->name : undef }
    method kind ()      { defined($xenofile) ? $xenofile->kind : 'library' }
    method plat ()      { $abi->os }
    method os ()        { $abi->os }
    method arch ()      { $abi->arch }
    method crt ()       { $abi->libc }
    method linkage ()   { $abi->linkage }
    method host_os ()   { $host_abi->os }
    method host_arch () { $host_abi->arch }
    method is_plat (@p) { $abi->is_plat(@p) }
    method is_arch (@a) { $abi->is_arch(@a) }
    method is_cross ()   { $abi->is_cross($host_abi) }
    method is_linux ()   { $abi->os eq 'linux' }
    method is_windows () { $abi->is_windows }
    method is_apple ()   { $abi->is_apple }
    method is_darwin ()  { $abi->os eq 'macosx' }
    method is_macos()    { $self->is_darwin }
    method is_bsd ()     { $abi->is_bsd }
    method is_posix ()   { $abi->is_posix }
    method is_mingw ()   { $abi->is_mingw }
    method is_msvc ()    { $abi->os eq 'windows' && $abi->libc eq 'msvc' }
    method is_android () { $abi->os eq 'android' }
    method is_wasm ()    { $abi->os eq 'wasm' }
    method is_sunos ()   { $abi->is_sunos }
    method is_shared ()  { exists( $options->{shared} ) ? !!$options->{shared} : $abi->is_shared }
    method is_static ()  { !$self->is_shared }
    method is_termux ()  { $abi->is_termux }

    method is_subhost (@hosts) {
        return Xeno::Util::is_subhost( $host_abi, @hosts );
    }

    method is_debug () {
        my $m = lc( $options->{mode} // $options->{build_type} // '' );
        return $m eq 'debug' || ( $options->{debug} ? true : false );
    }
    method options ()          { +{ $options->%* } }
    method explicit_options () { +{ $explicit_options->%* } }
    method option         ($k) { $options->{$k} }
    method config         ($k) { $options->{$k} }
    method config_was_set ($k) { $explicit_options->{$k} ? true : false }
    method config_changed ($k) { $changed_opts->{$k}     ? true : false }

    method config_set ( $k, $v ) {
        $options->{$k}          = $v;
        $explicit_options->{$k} = true;
        $changed_opts->{$k}     = true;
        return $self;
    }
    method set_option ( $k, $v )  { $self->config_set( $k, $v ) }
    method requires ()            { $requires->@* }
    method requires_tool ()       { $requires_tool->@* }
    method recommends ()          { $recommends->@* }
    method conflicts ()           { $conflicts->@* }
    method private_deps ()        { +{ $private_deps->%* } }
    method is_private_dep ($name) { $private_deps->{$name} ? true : false }
    method cflags ()              { $cflags->@* }
    method cxxflags ()            { $cxxflags->@* }
    method defines ()             { $defines->@* }
    method ldflags ()             { $ldflags->@* }
    method frameworks ()          { $frameworks->@* }
    method libs ()                { $libs->@* }
    method syslinks ()            { $syslinks->@* }
    method include_dirs ()        { $include_dirs->@* }
    method linkdirs ()            { $linkdirs->@* }
    method rpathdirs ()           { $rpathdirs->@* }
    method policies ()            { +{ $policies->%* } }
    method policy ($name)         { $policies->{$name} }
    method link_groups ()         { $link_groups->@* }

    method receipt_env () {
        +{  map {
                my $v = $receipt_env->{$_};
                $_ => ( ref($v) eq 'ARRAY' ? [ $v->@* ] : $v );
            } keys $receipt_env->%*
        };
    }
    method pathenvs () { +{ $pathenvs->%* } }

    method set_policy ( $name, $val = true ) {
        $policies->{$name} = $val;
        $self;
    }

    method set_source ($s) {
        $source = $s;
        $self;
    }
    method set_sourcedir ($d) { $source_dir_ov = $d; $self }

    method set_receipt_env (@args) {
        return $self unless @args;
        if ( @args == 1 && ref( $args[0] ) eq 'HASH' ) {
            @args = $args[0]->%*;
        }
        while ( @args >= 2 ) {
            my ( $k, $v ) = ( shift @args, shift @args );
            next unless defined $k && $k ne '';
            $receipt_env->{$k} = ref($v) eq 'ARRAY' ? [ $v->@* ] : $v;
        }
        if ( @args == 1 ) {
            die "set_receipt_env expects key/value pairs\n";
        }
        $self;
    }

    method mark_as_pathenv (@vars) {
        for my $v (@vars) {
            $pathenvs->{$v} = true if defined $v && $v ne '';
        }
        $self;
    }
    my sub parse_dep_args (@args) {
        my @specs;
        my %ov;
        my $private = false;
        while (@args) {
            my $item = shift @args;
            if ( !ref($item) && defined($item) && $item =~ /\A(?:private|configs|opts|with|without|version)\z/ && @args ) {
                unshift @args, $item;
                my %kv = @args;
                $private     = true                                    if delete $kv{private};
                $ov{opts}    = delete $kv{configs} // delete $kv{opts} if exists $kv{configs} || exists $kv{opts};
                $ov{with}    = delete $kv{with}                        if exists $kv{with};
                $ov{without} = delete $kv{without}                     if exists $kv{without};
                $ov{version} = delete $kv{version}                     if exists $kv{version};
                last;
            }
            elsif ( ref($item) eq 'HASH' ) {
                my %kv = $item->%*;
                $private     = true                      if $kv{private};
                $ov{opts}    = $kv{configs} // $kv{opts} if exists $kv{configs} || exists $kv{opts};
                $ov{with}    = $kv{with}                 if exists $kv{with};
                $ov{without} = $kv{without}              if exists $kv{without};
                $ov{version} = $kv{version}              if exists $kv{version};
            }
            elsif ( defined $item ) {
                push @specs, $item;
            }
        }
        my @out = map {
            my $s = $_ isa Xeno::Spec ? $_ : Xeno::Spec->parse($_);
            %ov ? $s->with_overrides(%ov) : $s;
        } @specs;
        return ( \@out, $private );
    }

    method add_requires (@args) {
        my ( $specs, $private ) = parse_dep_args(@args);
        push @$requires, @$specs;
        if ($private) {
            $private_deps->{ $_->name } = true for @$specs;
        }
        $self;
    }
    method add_dep (@args) { $self->add_requires(@args) }

    # TODO: dep() is available during build/install in xmake; during on_load evaluation
    # dependency receipts are not resolved yet, so return undef.
    method dep ( $name = undef ) { return undef }

    method add_requires_tool (@args) {
        my ($specs) = parse_dep_args(@args);
        push @$requires_tool, @$specs;
        return $self;
    }
    method add_tool (@args) { $self->add_requires_tool(@args) }

    method add_recommends (@args) {
        my ( $specs, $private ) = parse_dep_args(@args);
        push @$recommends, @$specs;
        if ($private) {
            $private_deps->{ $_->name } = true for @$specs;
        }
        return $self;
    }

    method add_conflicts (@args) {
        my ($specs) = parse_dep_args(@args);
        push @$conflicts, @$specs;
        return $self;
    }
    method add_cflags       (@v)       { push @$cflags,       @v; $self }
    method add_cxxflags     (@v)       { push @$cxxflags,     @v; $self }
    method add_cxflags      (@v)       { push @$cflags,       @v; push @$cxxflags, @v; $self }
    method add_defines      (@v)       { push @$defines,      @v; $self }
    method add_ldflags      (@v)       { push @$ldflags,      @v; $self }
    method add_frameworks   (@v)       { push @$frameworks,   @v; $self }
    method add_libs         (@v)       { push @$libs,         @v; $self }
    method add_links        (@v)       { push @$libs,         @v; $self }
    method add_syslinks     (@v)       { push @$syslinks,     @v; $self }
    method add_includedirs  (@v)       { push @$include_dirs, @v; $self }
    method add_include_dirs (@v)       { push @$include_dirs, @v; $self }
    method add_linkdirs     (@v)       { push @$linkdirs,     @v; $self }
    method add_rpathdirs    (@v)       { push @$rpathdirs,    @v; $self }
    method add_runenvs      ( $k, @v ) { $self->add_pathenv( $k, @v ) }

    method add_linkgroups (@v) {
        push @$link_groups, map { ref($_) eq 'ARRAY' ? [ $_->@* ] : [$_] } @v;
        $self;
    }
    method add_urls     (@args) { push @$source_urls, \@args; $self }
    method add_versions (@args) { push @$source_vers, \@args; $self }
    method add_version  (@args) { push @$source_vers, \@args; $self }

    method add_pathenv ( $k, @dirs ) {
        return $self unless defined $k && $k ne '' && @dirs;
        my @cur = ref( $receipt_env->{$k} ) eq 'ARRAY' ? $receipt_env->{$k}->@* : ();
        $receipt_env->{$k} = [ Xeno::Util::dedup_first( @cur, grep { defined && $_ ne '' } @dirs ) ];
        return $self;
    }

    method add_env ( $k, @vals ) {
        state $LIST_PATHENVS //= {
            map { $_ => true }
                qw[
                PATH LD_LIBRARY_PATH DYLD_LIBRARY_PATH PKG_CONFIG_PATH CMAKE_PREFIX_PATH
                PERL5LIB PYTHONPATH CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH LIBRARY_PATH
                ]
        };
        return $self unless defined $k && $k ne '' && @vals;
        if ( @vals > 1 || ref( $receipt_env->{$k} ) eq 'ARRAY' || ref( $vals[0] ) eq 'ARRAY' || $LIST_PATHENVS->{$k} ) {
            my @flat = map { ref($_) eq 'ARRAY' ? @$_ : $_ } @vals;
            return $self->add_pathenv( $k, @flat );
        }
        return $self->set_receipt_env( $k, $vals[0] );
    }

    method xeno_dir () {
        return defined($xenofile) && defined( $xenofile->file_path ) ? File::Basename::dirname( $xenofile->file_path ) : undef;
    }
    method scriptdir () { $self->xeno_dir }

    method asset_path ($rel) {
        my $rdir = $self->xeno_dir // return $rel;
        return $rel if File::Spec->file_name_is_absolute($rel);
        my $direct = File::Spec->catfile( $rdir, $rel );
        return $direct if -e $direct;
        my $port = File::Spec->catfile( $rdir, 'port', $rel );
        return $port if -e $port;
        return $direct;
    }
    method env ()   { +{ $env->%* } }
    method deps ()  { $deps->@* }
    method tools () { $tools->@* }

    method tool ($tool_name) {
        for my $t ( $tools->@* ) {
            return $t if $t->name eq $tool_name;
        }
        return undef;
    }

    method find_tool ($bin) {
        return Xeno::Util::find_in_env_path( $bin, $env, $host_abi );
    }

    method tool_bin ( $tool_name, $bin = $tool_name ) {
        if ( my $t = $self->tool($tool_name) ) {
            my @bdirs = $t->bin_dirs;
            if (@bdirs) {
                my $sep = $host_abi->is_windows ? ';' : $Config{path_sep};
                my $hit = Xeno::Util::find_in_env_path( $bin, { %$env, PATH => join( $sep, @bdirs ) }, $host_abi );
                return $hit if defined $hit;
            }
        }
        return $self->find_tool($bin);
    }

    method has_tool (@names) {
        for my $n (@names) {
            return true if defined( $self->tool($n) ) || defined( $self->find_tool($n) );
        }
        return false;
    }

    method _with_probe_env (%ov) {
        my $ctx = __CLASS__->new(
            abi              => $abi,
            host_abi         => $host_abi,
            version          => $version,
            source           => $source,
            xenofile         => $xenofile,
            options          => $options,
            explicit_options => $explicit_options,
            env              => exists $ov{env}        ? $ov{env}        : $env,
            cmd_runner       => exists $ov{cmd_runner} ? $ov{cmd_runner} : $cmd_runner,
            deps             => exists $ov{deps}       ? $ov{deps}       : $deps,
            tools            => exists $ov{tools}      ? $ov{tools}      : $tools
        );
        $ctx->add_cflags(@$cflags)             if @$cflags;
        $ctx->add_cxxflags(@$cxxflags)         if @$cxxflags;
        $ctx->add_defines(@$defines)           if @$defines;
        $ctx->add_ldflags(@$ldflags)           if @$ldflags;
        $ctx->add_frameworks(@$frameworks)     if @$frameworks;
        $ctx->add_libs(@$libs)                 if @$libs;
        $ctx->add_syslinks(@$syslinks)         if @$syslinks;
        $ctx->add_include_dirs(@$include_dirs) if @$include_dirs;
        $ctx->add_linkdirs(@$linkdirs)         if @$linkdirs;
        $ctx->add_rpathdirs(@$rpathdirs)       if @$rpathdirs;
        $ctx->add_linkgroups(@$link_groups)    if @$link_groups;
        $ctx->set_policy( $_, $policies->{$_} ) for keys %$policies;
        return $ctx;
    }

    method _build_probe_ctx () {
        require File::Temp;
        require Xeno::Build::Context;
        require Xeno::Receipt;
        $_probe_dir //= File::Temp->newdir();
        my $tmp_root = $_probe_dir->dirname;
        my $r_name   = $self->name // 'xeno';
        my $r_kind   = $self->kind;
        my $dummy    = Xeno::Receipt->new(
            name         => $r_name,
            version      => $version,
            kind         => $r_kind,
            source       => 'sandbox',
            abi_key      => $abi->abi_key($r_kind),
            prefix       => $tmp_root,
            include_dirs => [ $include_dirs->@* ],
            lib_dirs     => [ $linkdirs->@* ],
            defines      => [ $defines->@* ],
            cflags       => [ $cflags->@* ],
            ldflags      => [ $ldflags->@* ],
            frameworks   => [ $frameworks->@* ],
            libs         => [ $libs->@*, $syslinks->@* ],
            link_groups  => [ $link_groups->@* ]
        );
        return Xeno::Build::Context->new(
            abi         => $abi,
            host_abi    => $host_abi,
            name        => $r_name,
            version     => $version,
            kind        => $r_kind,
            src_dir     => $tmp_root,
            build_dir   => $tmp_root,
            stage_dir   => $tmp_root,
            prefix      => $tmp_root,
            options     => $options,
            deps        => $deps,
            tools       => $tools,
            env         => $env,
            cmd_runner  => $cmd_runner,
            policies    => $policies,
            receipt     => $dummy,
            strict_test => true
        );
    }
    method check_csnippets   (@args) { $self->_build_probe_ctx->check_csnippets(@args) }
    method check_cxxsnippets (@args) { $self->_build_probe_ctx->check_cxxsnippets(@args) }
    method has_cincludes     (@args) { $self->_build_probe_ctx->has_cincludes(@args) }
    method has_cxxincludes   (@args) { $self->_build_probe_ctx->has_cxxincludes(@args) }
    method has_cfuncs        (@args) { $self->_build_probe_ctx->has_cfuncs(@args) }
    method has_cxxfuncs      (@args) { $self->_build_probe_ctx->has_cxxfuncs(@args) }
    method has_ctypes        (@args) { $self->_build_probe_ctx->has_ctypes(@args) }
    method has_cxxtypes      (@args) { $self->_build_probe_ctx->has_cxxtypes(@args) }
    #
    method _source_urls ()          { $source_urls->@* }
    method _source_vers ()          { $source_vers->@* }
    method _source_dir_ov ()        {$source_dir_ov}
    method _source_hook_ran ()      {$_source_hook_ran}
    method _mark_source_hook_ran () { $_source_hook_ran = true }
};
#
1;
