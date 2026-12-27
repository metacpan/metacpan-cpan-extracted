use v5.40;
use experimental qw[class builtin];
#
class Xeno::Build::Context v0.0.3 {
    use Config qw[%Config];
    use Cwd;
    use File::Path qw[make_path remove_tree];
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Receipt;
    use Xeno::Util;
    #
    my $SNIPPET_SEQ = 0;
    #
    field $abi       : param : reader;
    field $host_abi  : param : reader //= Xeno::ABI->host_abi;
    field $name      : param : reader;
    field $version   : param : reader;
    field $kind      : param : reader = 'library';
    field $src_dir   : param : reader;
    field $build_dir : param : reader;
    field $xeno_dir  : param : reader = undef;
    field $stage_dir : param : reader;
    field $prefix    : param : reader //= $stage_dir;
    field $options   : param = {};
    field $deps      : param = [];
    field $tools     : param = [];
    field $env       : param = {};
    field $syslinks = [];
    field $jobs       : param : reader = 1;
    field $cmd_runner : param : reader = undef;
    field $builder    : param = undef;
    field $policies   : param = {};
    field $driver     : param : reader = undef;
    field $source     : param : reader = undef;
    field $cflags       = [];
    field $cxxflags     = [];
    field $defines      = [];
    field $ldflags      = [];
    field $frameworks   = [];
    field $libs         = [];
    field $include_dirs = [];
    field $lib_dirs     = [];
    field $bin_dirs     = [];
    field $shared_libs  = [];
    field $static_libs  = [];
    field $receipt     : param : reader = undef;
    field $receipt_env : param = {};
    field $pathenvs    : param = {};
    field $strict_test : param : reader = false;
    field $link_groups = [];
    #
    ADJUST {
        die "Build::Context 'abi' must be a Xeno::ABI\n"      unless $abi isa Xeno::ABI;
        die "Build::Context 'host_abi' must be a Xeno::ABI\n" unless $host_abi isa Xeno::ABI;
        $options     = { $options->%* };
        $deps        = [ $deps->@* ];
        $tools       = [ $tools->@* ];
        $env         = { $env->%* };
        $policies    = { $policies->%* };
        $receipt_env = {
            map {
                my $v = $receipt_env->{$_};
                $_ => ( ref($v) eq 'ARRAY' ? [ $v->@* ] : $v );
            } keys $receipt_env->%*
        };
        $pathenvs = { $pathenvs->%* };
    }
    method plat ()      { $abi->os }
    method os ()        { $abi->os }
    method arch ()      { $abi->arch }
    method crt ()       { $abi->libc }
    method linkage ()   { $self->is_shared ? 'shared' : 'static' }
    method host_os ()   { $host_abi->os }
    method host_arch () { $host_abi->arch }
    method is_plat (@p) { $abi->is_plat(@p) }
    method is_arch (@a) { $abi->is_arch(@a) }
    method is_cross ()    { $abi->is_cross($host_abi) }
    method is_linux ()    { $abi->os eq 'linux' }
    method is_windows ()  { $abi->is_windows }
    method is_apple ()    { $abi->is_apple }
    method is_darwin ()   { $abi->os eq 'macosx' }
    method is_macos()     { $self->is_darwin; }
    method is_bsd ()      { $abi->is_bsd }
    method is_posix ()    { $abi->is_posix }
    method is_mingw ()    { $abi->is_mingw }
    method is_msvc ()     { $abi->os eq 'windows' && $abi->libc eq 'msvc' }
    method is_android ()  { $abi->os eq 'android' }
    method is_wasm ()     { $abi->os eq 'wasm' }
    method is_sunos ()    { $abi->is_sunos }
    method is_shared ()   { exists( $options->{shared} ) ? !!$options->{shared} : $abi->is_shared }
    method is_static ()   { !$self->is_shared }
    method is_termux ()   { $abi->is_termux }
    method config ($k)    { $options->{$k} }
    method policies ()    { +{ $policies->%* } }
    method policy ($k)    { $policies->{$k} }
    method link_groups () { $link_groups->@* }

    method receipt_env () {
        +{  map {
                my $v = $receipt_env->{$_};
                $_ => ( ref($v) eq 'ARRAY' ? [ $v->@* ] : $v );
            } keys $receipt_env->%*
        };
    }
    method pathenvs ()     { +{ $pathenvs->%* } }
    method is_pathenv ($k) { $pathenvs->{$k} ? true : false }

    method is_subhost (@hosts) {
        return Xeno::Util::is_subhost( $host_abi, @hosts );
    }

    method is_debug () {
        my $m = lc( $options->{mode} // $options->{build_type} // '' );
        return $m eq 'debug' || ( $options->{debug} ? true : false );
    }
    method options ()  { +{ $options->%* } }
    method option ($k) { $options->{$k} }
    method env ()      { +{ $env->%* } }
    method syslinks () { $syslinks->@* }
    method deps ()     { $deps->@* }
    method tools ()    { $tools->@* }

    method set_env ( $k, $v ) {
        $env->{$k} = $v;
        return $self;
    }

    method prepend_env_path ( $var, @dirs ) {
        return $self unless @dirs;
        my $sep = $host_abi->is_windows                         ? ';'                               : $Config{path_sep};
        my @cur = defined( $env->{$var} ) && $env->{$var} ne '' ? split( /\Q$sep\E/, $env->{$var} ) : ();
        $env->{$var} = join( $sep, Xeno::Util::dedup_first( @dirs, @cur ) );
        return $self;
    }

    method mark_as_pathenv (@vars) {
        for my $v (@vars) {
            $pathenvs->{$v} = true if defined $v && $v ne '';
        }
        return $self;
    }

    method dep ($pkg_name) {
        for my $r ( $deps->@* ) {
            return $r if $r->name eq $pkg_name;
        }
        return undef;
    }

    method dep_closure () {
        return undef unless $deps->@*;
        my $first = $deps->[0];
        return @{$deps} > 1 ? $first->combine( @{$deps}[ 1 .. $#$deps ] ) : $first;
    }
    method cflags ()       { $cflags->@* }
    method cxxflags ()     { $cxxflags->@* }
    method defines ()      { $defines->@* }
    method ldflags ()      { $ldflags->@* }
    method frameworks ()   { $frameworks->@* }
    method libs ()         { $libs->@* }
    method include_dirs () { $include_dirs->@* }
    method lib_dirs ()     { $lib_dirs->@* }
    method bin_dirs ()     { $bin_dirs->@* }
    method shared_libs ()  { $shared_libs->@* }
    method static_libs ()  { $static_libs->@* }
    method add_cflags       (@v) { push @$cflags,       @v; }
    method add_cxxflags     (@v) { push @$cxxflags,     @v; }
    method add_cxflags      (@v) { push @$cflags,       @v; push @$cxxflags, @v; }
    method add_defines      (@v) { push @$defines,      @v; }
    method add_ldflags      (@v) { push @$ldflags,      @v; }
    method add_frameworks   (@v) { push @$frameworks,   @v; }
    method add_libs         (@v) { push @$libs,         @v; }
    method add_syslinks     (@v) { push @$syslinks,     @v; }
    method add_includedirs  (@v) { push @$include_dirs, @v; }
    method add_include_dirs (@v) { push @$include_dirs, @v; }
    method add_lib_dirs     (@v) { push @$lib_dirs,     @v; }
    method add_bin_dirs     (@v) { push @$bin_dirs,     @v; }
    method add_shared_libs  (@v) { push @$shared_libs,  @v; }
    method add_static_libs  (@v) { push @$static_libs,  @v; }
    method add_linkgroups   (@v) { push @$link_groups,  @v; $self }

    method add_pathenv ( $k, @dirs ) {
        return $self unless defined $k && $k ne '' && @dirs;
        my @cur = ref( $receipt_env->{$k} ) eq 'ARRAY' ? $receipt_env->{$k}->@* : ();
        $receipt_env->{$k} = [ Xeno::Util::dedup_first( @cur, grep { defined && $_ ne '' } @dirs ) ];
        return $self;
    }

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

    method run_tool ( $tool_name, @args ) {
        my $bin = $self->tool_bin($tool_name) // $tool_name;
        return $self->run( $bin, @args );
    }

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
        return $self;
    }

    method set_meta (%fields) {
        push @$include_dirs, ( $fields{include_dirs} // [] )->@* if ref( $fields{include_dirs} ) eq 'ARRAY';
        push @$lib_dirs,     ( $fields{lib_dirs}     // [] )->@* if ref( $fields{lib_dirs} ) eq 'ARRAY';
        push @$bin_dirs,     ( $fields{bin_dirs}     // [] )->@* if ref( $fields{bin_dirs} ) eq 'ARRAY';
        push @$cflags,       ( $fields{cflags}       // [] )->@* if ref( $fields{cflags} ) eq 'ARRAY';
        push @$defines,      ( $fields{defines}      // [] )->@* if ref( $fields{defines} ) eq 'ARRAY';
        push @$ldflags,      ( $fields{ldflags}      // [] )->@* if ref( $fields{ldflags} ) eq 'ARRAY';
        push @$frameworks,   ( $fields{frameworks}   // [] )->@* if ref( $fields{frameworks} ) eq 'ARRAY';
        push @$libs,         ( $fields{libs}         // [] )->@* if ref( $fields{libs} ) eq 'ARRAY';
        push @$shared_libs,  ( $fields{shared_libs}  // [] )->@* if ref( $fields{shared_libs} ) eq 'ARRAY';
        push @$static_libs,  ( $fields{static_libs}  // [] )->@* if ref( $fields{static_libs} ) eq 'ARRAY';

        if ( ref( $fields{receipt_env} ) eq 'HASH' ) {
            for my ( $k, $v )( $fields{receipt_env}->%* ) {
                $self->set_receipt_env( $k, $v );
            }
        }
        return $self;
    }

    method _with_driver_opts (%opts) {
        my %merged_env = $env->%*;
        if ( ref( $opts{env} ) eq 'HASH' ) {
            for my ( $k, $v )( $opts{env}->%* ) {
                $merged_env{$k} = $v;
            }
        }
        my $ctx = __CLASS__->new(
            abi         => $abi,
            host_abi    => $host_abi,
            name        => $name,
            version     => $version,
            kind        => $kind,
            src_dir     => $src_dir,
            build_dir   => $opts{build_dir} // $build_dir,
            xeno_dir    => $opts{xeno_dir}  // $xeno_dir,
            stage_dir   => $opts{stage_dir} // $stage_dir,
            prefix      => $opts{prefix}    // $prefix,
            options     => $options,
            deps        => $deps,
            tools       => $tools,
            env         => \%merged_env,
            jobs        => $opts{jobs} // $jobs,
            cmd_runner  => $cmd_runner,
            builder     => $builder,
            policies    => $policies,
            driver      => $driver,
            source      => $source,
            receipt     => $receipt,
            receipt_env => $self->receipt_env,
            pathenvs    => $self->pathenvs,
            strict_test => exists $opts{strict_test} ? $opts{strict_test} : $strict_test
        );
        $ctx->add_cflags(@$cflags)             if @$cflags;
        $ctx->add_cxxflags(@$cxxflags)         if @$cxxflags;
        $ctx->add_defines(@$defines)           if @$defines;
        $ctx->add_ldflags(@$ldflags)           if @$ldflags;
        $ctx->add_frameworks(@$frameworks)     if @$frameworks;
        $ctx->add_libs(@$libs)                 if @$libs;
        $ctx->add_syslinks(@$syslinks)         if @$syslinks;
        $ctx->add_include_dirs(@$include_dirs) if @$include_dirs;
        $ctx->add_lib_dirs(@$lib_dirs)         if @$lib_dirs;
        $ctx->add_bin_dirs(@$bin_dirs)         if @$bin_dirs;
        $ctx->add_shared_libs(@$shared_libs)   if @$shared_libs;
        $ctx->add_static_libs(@$static_libs)   if @$static_libs;
        $ctx->add_linkgroups(@$link_groups)    if @$link_groups;
        return $ctx;
    }

    method _with_zig_cc ( $caps = undef, %opts ) {
        require Xeno::Tool::Zig;
        return Xeno::Tool::Zig->new->with_zig_cc( $self, $caps, %opts );
    }

    method cmake_install ( $configs = [], %opts ) {
        if ( !ref($configs) && defined($configs) ) {
            %opts    = ( $configs, %opts );
            $configs = delete $opts{configs} // [];
        }
        require Xeno::Build;
        my $b   = $builder // Xeno::Build->new( cmd_runner => $cmd_runner );
        my $ctx = %opts ? $self->_with_driver_opts(%opts) : $self;
        return $b->run_driver( 'cmake', $ctx, $configs, %opts );
    }

    method run_driver ( $driver_name, $driver_args = undef, %opts ) {
        require Xeno::Build;
        my $b   = $builder // Xeno::Build->new( cmd_runner => $cmd_runner );
        my $ctx = %opts ? $self->_with_driver_opts(%opts) : $self;
        return $b->run_driver( $driver_name, $ctx, $driver_args, %opts );
    }

    method meson_install ( $configs = [], %opts ) {
        if ( !ref($configs) && defined($configs) ) {
            %opts    = ( $configs, %opts );
            $configs = delete $opts{configs} // [];
        }
        require Xeno::Build;
        my $b   = $builder // Xeno::Build->new( cmd_runner => $cmd_runner );
        my $ctx = %opts ? $self->_with_driver_opts(%opts) : $self;
        return $b->run_driver( 'meson', $ctx, $configs, %opts );
    }

    method autotools_install ( $configs = [], %opts ) {
        if ( !ref($configs) && defined($configs) ) {
            %opts    = ( $configs, %opts );
            $configs = delete $opts{configs} // [];
        }
        require Xeno::Build;
        my $b   = $builder // Xeno::Build->new( cmd_runner => $cmd_runner );
        my $ctx = %opts ? $self->_with_driver_opts(%opts) : $self;
        return $b->run_driver( 'autotools', $ctx, $configs, %opts );
    }
    my sub norm_args ($v) {
        return () unless defined $v;
        return $v->@* if ref($v) eq 'ARRAY';
        return grep { $_ ne '' } split /\s+/, trim($v);
    }
    my sub parse_snippet_args (@args) {
        die "Snippet argument required\n" unless @args;
        my ( %snippets, %opts );
        if ( ref( $args[0] ) eq 'HASH' ) {
            my $href = shift @args;
            %snippets = $href->%*;
            die "Odd number of options passed to check_snippets\n" unless @args % 2 == 0;
            %opts = @args;
        }
        elsif ( @args % 2 == 1 ) {
            my $code = shift @args;
            %snippets = ( test => $code );
            %opts     = @args;
        }
        elsif ( @args == 2 && defined( $args[0] ) && $args[0] =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/ ) {
            %snippets = ( $args[0] => $args[1] );
        }
        elsif ( @args >= 2 && defined( $args[0] ) && $args[0] =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/ && defined( $args[1] ) && $args[1] =~ /[\n;{}#]/ ) {
            my ( $k, $v ) = ( shift @args, shift @args );
            %snippets = ( $k => $v );
            %opts     = @args;
        }
        else {
            my $code = shift @args;
            die "Odd number of options passed to check_snippets\n" unless @args % 2 == 0;
            %snippets = ( test => $code );
            %opts     = @args;
        }
        return ( \%snippets, \%opts );
    }
    my sub _adapt_snippet_flag ( $flag, $cbuilder_msvc ) {
        return $flag unless defined $flag;
        if ($cbuilder_msvc) {
            return "/std:$1" if $flag =~ /\A-std=(c\+\+\S+)\z/i;
            return "/D$1"    if $flag =~ /\A-D(.+)\z/;
            return "/I$1"    if $flag =~ /\A-I(.+)\z/;
        }
        else {
            return "-std=$1" if $flag =~ /\A\/std:(c\+\+\S+)\z/i;
            return "-D$1"    if $flag =~ /\A\/D(.+)\z/;
            return "-I$1"    if $flag =~ /\A\/I(.+)\z/;
        }
        return $flag;
    }

    method _check_snippets ( $is_cxx, @args ) {
        my ( $snippets, $opts ) = parse_snippet_args(@args);
        if ( ref($cmd_runner) eq 'CODE' ) {
            for my $sname ( sort keys $snippets->%* ) {
                $cmd_runner->(
                    [ ( $is_cxx ? 'check_cxxsnippets' : 'check_csnippets' ), $sname ],
                    code    => $snippets->{$sname},
                    context => $self,
                    $opts->%*
                );
            }
            return true;
        }
        my $perl_abi     = Xeno::ABI->perl_abi;
        my $perl_is_msvc = ( $perl_abi->os eq 'windows' && $perl_abi->libc eq 'msvc' ) ? true : false;
        my $abi_mismatch = $abi->os ne $perl_abi->os || $abi->arch ne $perl_abi->arch || ( $self->is_msvc != $perl_is_msvc );
        return true if ( $self->is_cross || $abi_mismatch ) && !$opts->{allow_cross};
        #
        require Xeno::Capabilities;
        my $caps     = Xeno::Capabilities->new( host_abi => $host_abi, env => $env );
        my $cmp_info = $is_cxx ? $caps->cxx_compiler : $caps->c_compiler;
        my $has_cmp  = $cmp_info->{available};
        my $is_zig   = ( ( $cmp_info->{via} // '' ) =~ /\Azig-c/ );
        if ( !$has_cmp || $is_zig ) {
            my $need  = $is_cxx ? 'cxx_compiler' : 'c_compiler';
            my @hints = $caps->remediation_for($need);
            my $hint  = @hints ? " ($hints[0])" : '';
            if ( $strict_test || $opts->{strict} ) {
                my $reason = $is_zig ? 'ExtUtils::CBuilder does not support zig cc verification' : 'no working compiler found';
                die "Snippet test requires a working " . ( $is_cxx ? 'C++' : 'C' ) . " compiler: $reason$hint\n";
            }
            warn "Skipping " .
                ( $is_cxx ? 'C++' : 'C' ) .
                " snippet test for '$name': " .
                ( $is_zig ? 'ExtUtils::CBuilder does not support zig cc verification' : 'no working compiler found' ) .
                "$hint\n";
            return true;
        }
        #
        require ExtUtils::CBuilder;
        my $host_os = $host_abi->os;
        my $is_msvc = ( $host_os eq 'windows' && ( $Config{ccname} // $Config{cc} // '' ) =~ /\Acl(?:\.exe)?\z/i ) ? true : false;
        my $eff     = $receipt;
        if ( !defined $eff ) {
            require Xeno::Build;
            my $b       = $builder // Xeno::Build->new( cmd_runner => $cmd_runner );
            my $scanned = $b->scan_stage( $stage_dir, $abi, $kind );
            $eff = Xeno::Receipt->new(
                name    => $name,
                version => $version,
                kind    => $kind,
                source  => 'sandbox',
                abi_key => $abi->abi_key($kind),
                prefix  => $stage_dir,
                $scanned->%*
            );
        }
        my $effective  = @$deps ? $eff->combine(@$deps) : $eff;
        my @inc_dirs   = ( $effective->include_dirs, norm_args( $opts->{include_dirs} ) );
        my @comp_flags = (
            ( map { $is_msvc ? "/D$_" : "-D$_" } ( $effective->defines, norm_args( $opts->{defines} ) ) ),
            ( $is_cxx ? () : ( $effective->cflags, norm_args( $opts->{cflags} ) ) ),
            ( map { _adapt_snippet_flag( $_, $is_msvc ) } norm_args( $opts->{cxflags} ) ),
            +( $is_cxx ? ( map { _adapt_snippet_flag( $_, $is_msvc ) } norm_args( $opts->{cxxflags} ) ) : () )
        );
        my $static_link = $self->is_static;
        my @link_flags  = (
            ( map {"-L$_"} $effective->lib_dirs ),
            $effective->link_flags_list( msvc => $is_msvc, static => $static_link, os => $host_os, rpath => ( !$is_msvc && $host_os ne 'windows' ) ),
            ( ( !$is_msvc && $host_os eq 'windows' ) ? ('-mconsole') : () ),
            norm_args( $opts->{ldflags} )
        );
        my $work = File::Spec->catdir( $build_dir, "xeno-snippet-$$-" . ++$SNIPPET_SEQ );
        make_path($work);
        my $ok = eval {
            local %ENV = $effective->build_env( $env, os => $host_os )->%*;
            my %cb_args = ( quiet => !( $opts->{verbose} // false ) );
            if ( $is_cxx && defined( my $ccf = $Config{ccflags} ) ) {
                ( my $clean_ccf = $ccf ) =~ s/(?:\A|\s)-std=(?:c|gnu)\d+\b//g;
                $cb_args{config} = { ccflags => $clean_ccf } if $clean_ccf ne $ccf;
            }
            my $cb = ExtUtils::CBuilder->new(%cb_args);
            if ($is_cxx) {
                unless ( $cb->have_cplusplus ) {
                    die "check_cxxsnippets requires a working C++ compiler\n" if $strict_test || $opts->{strict};
                    warn "Skipping C++ snippet test for '$name': ExtUtils::CBuilder found no working C++ compiler\n";
                    return 1;
                }
            }
            else {
                unless ( $cb->have_compiler ) {
                    die "check_csnippets requires a working C compiler\n" if $strict_test || $opts->{strict};
                    warn "Skipping C snippet test for '$name': ExtUtils::CBuilder found no working C compiler\n";
                    return 1;
                }
            }
            my $ext    = $is_cxx ? 'cpp' : 'c';
            my $do_run = $opts->{run} // $opts->{tryrun} // false;

            # Default to compile-only: most snippet checks don't define main(); link/run only when requested.
            my $do_link    = $opts->{link} // ( $do_run ? true : !( $opts->{compile_only} // true ) );
            my @extra_incs = ref( $opts->{includes} ) eq 'ARRAY' ? $opts->{includes}->@* :
                ( defined( $opts->{includes} ) && $opts->{includes} ne '' ? ( $opts->{includes} ) : () );
            my $inc_hdr = join( '', map { /\A["<]/ ? "#include $_\n" : "#include <$_>\n" } grep { defined && $_ ne '' } @extra_incs );
            for my $sname ( sort keys $snippets->%* ) {
                ( my $safe = $sname ) =~ s{[^A-Za-z0-9_.-]}{_}g;
                my $src_file = File::Spec->catfile( $work, "$safe.$ext" );
                Xeno::Util::write_bytes( $src_file, $inc_hdr . $snippets->{$sname} );
                my $obj = $cb->compile(
                    source               => $src_file,
                    'C++'                => ( $is_cxx ? 1 : 0 ),
                    include_dirs         => \@inc_dirs,
                    extra_compiler_flags => \@comp_flags
                );
                if ($do_link) {
                    my $exe = $cb->link_executable( objects => [$obj], extra_linker_flags => \@link_flags );
                    if ($do_run) {
                        my $rc = system($exe);
                        die "Snippet '$sname' failed at runtime (exit " . ( $rc >> 8 ) . ")\n" unless $rc == 0;
                    }
                }
            }
            1;
        };
        my $err = $@;
        remove_tree($work) if -d $work;
        die $err unless $ok;
        return true;
    }
    method check_csnippets   (@args) { $self->_check_snippets( false, @args ) }
    method check_cxxsnippets (@args) { $self->_check_snippets( true,  @args ) }

    method run_in ( $dir, @cmd ) {
        die "Command list must be non-empty\n" unless @cmd;
        my $cwd = $dir // $build_dir;
        if ( ref($cmd_runner) eq 'CODE' ) {
            return $cmd_runner->( \@cmd, cwd => $cwd, env => { $env->%* }, context => $self );
        }
        my $exe = $cmd[0];
        if ( defined $exe && $exe !~ m{[/\\]} ) {
            my $resolved = Xeno::Util::find_in_env_path( $exe, $env, $host_abi );
            if ( !defined $resolved ) {
                require Xeno::Capabilities;
                my $caps  = Xeno::Capabilities->new( host_abi => $host_abi, env => $env );
                my $key   = $exe =~ /\A(?:nmake|gmake|mingw32-make)\z/i ? 'make' : $exe;
                my @hints = $caps->remediation_for($key);
                my $hint  = @hints ? "\nHint: $hints[0]" : '';
                die "Required tool '$exe' is not installed or not on PATH$hint\n";
            }
        }
        my $orig_cwd = Cwd::getcwd();
        chdir($cwd) or die "Cannot chdir to '$cwd': $!\n";
        my $rc;
        my $ok = eval {
            local %ENV = $env->%*;
            $rc = system(@cmd);
            1;
        };
        my $err = $@;
        if ( !chdir($orig_cwd) ) {
            die $err unless $ok;
            die "Cannot restore cwd '$orig_cwd': $!\n";
        }
        die $err unless $ok;
        die "Failed to execute '$exe': $!\n" if $rc == -1;
        die 'Command failed (exit ' . ( $rc >> 8 ) . "): @cmd\n" unless $rc == 0;
        return true;
    }

    method run (@cmd) {
        return $self->run_in( $build_dir, @cmd );
    }

    method run_src (@cmd) {
        return $self->run_in( $src_dir, @cmd );
    }
    method scriptdir () {$xeno_dir}

    method port_dir ( $sub = 'port' ) {
        return undef unless defined $xeno_dir && $xeno_dir ne '';
        my $d = File::Spec->catdir( $xeno_dir, $sub );
        return -d $d ? $d : undef;
    }

    method asset_path ($rel) {
        return $rel unless defined $xeno_dir && $xeno_dir ne '' && !File::Spec->file_name_is_absolute($rel);
        my $direct = File::Spec->catfile( $xeno_dir, $rel );
        return $direct if -e $direct;
        my $port = File::Spec->catfile( $xeno_dir, 'port', $rel );
        return $port if -e $port;
        return $direct;
    }

    method copy_port ( $sub = 'port', $dest = $src_dir ) {
        my $pdir = $self->port_dir($sub) // die "Port directory '$sub' not found next to xenofile '$name'\n";
        Xeno::Util::copy_tree( $pdir, $dest );
        return $dest;
    }
    method add_links    (@v)       { push @$libs,     @v; $self }
    method add_linkdirs (@v)       { push @$lib_dirs, @v; $self }
    method add_runenvs  ( $k, @v ) { $self->add_pathenv( $k, @v ) }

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

    method _with_msvc_env ( $caps = undef ) {
        return $self if defined($cmd_runner) || !$host_abi->is_windows || $abi->is_mingw;
        return $self if defined( $env->{VSINSTALLDIR} ) || defined( $env->{VCToolsInstallDir} );
        require Xeno::Capabilities;
        $caps //= Xeno::Capabilities->new( host_abi => $host_abi, env => $env );
        my $vc_env = $caps->msvc_env($abi);
        return %$vc_env ? $self->_with_driver_opts( env => $vc_env ) : $self;
    }

    method replace_in_file ( $file, $pattern, $replacement, %opts ) {
        die "replace_in_file requires a file path\n" unless defined $file && $file ne '';
        my $target = $file;
        if ( !File::Spec->file_name_is_absolute($target) && !-e $target ) {
            my $cand = File::Spec->catfile( $src_dir, $target );
            $target = $cand if -e $cand;
        }
        my $content = Xeno::Util::read_bytes($target);
        my $re      = $opts{plain}         ? qr/\Q$pattern\E/                     : ( ref($pattern) eq 'Regexp' ? $pattern : qr/$pattern/ );
        my $global  = exists $opts{global} ? $opts{global}                        : true;
        my $count   = $global              ? ( $content =~ s/$re/$replacement/g ) : ( $content =~ s/$re/$replacement/ );
        Xeno::Util::write_bytes( $target, $content ) if $count;
        return $count ? $count : 0;
    }

    method _has_includes ( $is_cxx, $includes, %opts ) {
        my @incs = ref($includes) eq 'ARRAY' ? @$includes : ($includes);
        my $code = join( '', map {"#include <$_>\n"} @incs ) . "int main(void) { return 0; }\n";
        return eval { $self->_check_snippets( $is_cxx, $code, %opts, compile_only => 1, strict => ( $opts{strict} // true ) ); 1 } ? true : false;
    }
    method has_cincludes   ( $includes, %opts ) { $self->_has_includes( false, $includes, %opts ) }
    method has_cxxincludes ( $includes, %opts ) { $self->_has_includes( true,  $includes, %opts ) }

    method _has_funcs ( $is_cxx, $funcs, %opts ) {
        my @flist = ref($funcs) eq 'ARRAY'            ? @$funcs             : ($funcs);
        my @incs  = ref( $opts{includes} ) eq 'ARRAY' ? $opts{includes}->@* : ( defined( $opts{includes} ) ? ( $opts{includes} ) : () );
        my $hdr   = join( '', map {"#include <$_>\n"} @incs );
        my $body  = '';
        my $idx   = 0;
        for my $f (@flist) {
            ++$idx;
            if ( $f =~ /\(/ ) {
                $body .= "    (void)($f);\n";
            }
            elsif (@incs) {
                $body .= "    volatile void *p_$idx = (void*)&$f;\n    (void)p_$idx;\n";
            }
            else {
                $hdr  .= $is_cxx ? "extern \"C\" void $f(void);\n" : "extern void $f(void);\n";
                $body .= "    volatile void *p_$idx = (void*)&$f;\n    (void)p_$idx;\n";
            }
        }
        my $code = $hdr . "int main(void) {\n${body}    return 0;\n}\n";
        my %call = %opts;
        delete $call{includes};

        # Function checks need linking to confirm the symbol exists.
        return eval { $self->_check_snippets( $is_cxx, $code, %call, link => 1, strict => ( $opts{strict} // true ) ); 1 } ? true : false;
    }
    method has_cfuncs   ( $funcs, %opts ) { $self->_has_funcs( false, $funcs, %opts ) }
    method has_cxxfuncs ( $funcs, %opts ) { $self->_has_funcs( true,  $funcs, %opts ) }

    method _has_types ( $is_cxx, $types, %opts ) {
        my @tlist = ref($types) eq 'ARRAY'            ? @$types             : ($types);
        my @incs  = ref( $opts{includes} ) eq 'ARRAY' ? $opts{includes}->@* : ( defined( $opts{includes} ) ? ( $opts{includes} ) : () );
        my $hdr   = join( '', map {"#include <$_>\n"} @incs );
        my $body  = join( '', map {"    (void)sizeof($_);\n"} @tlist );
        my $code  = $hdr . "int main(void) {\n${body}    return 0;\n}\n";
        my %call  = %opts;
        delete $call{includes};
        return eval { $self->_check_snippets( $is_cxx, $code, %call, compile_only => 1, strict => ( $opts{strict} // true ) ); 1 } ? true : false;
    }
    method has_ctypes   ( $types, %opts ) { $self->_has_types( false, $types, %opts ) }
    method has_cxxtypes ( $types, %opts ) { $self->_has_types( true,  $types, %opts ) }
} 1;
