use v5.40;
use experimental qw[class builtin];
class Xeno::Receipt v0.0.3 {
    use Config qw[%Config];
    use Xeno::Util;
    #
    my %VALID_KINDS   = map { $_ => true } qw[library header_only binary toolchain meta];
    my %VALID_SOURCES = map { $_ => true } qw[sandbox system];
    #
    field $schema_version : param : reader = 1;
    field $name              : param : reader;
    field $version           : param : reader = undef;
    field $description       : param : reader = undef;
    field $homepage          : param : reader = undef;
    field $license           : param : reader = undef;
    field $authors           : param = [];
    field $metadata          : param = {};
    field $kind              : param : reader = 'library';
    field $source            : param : reader = 'sandbox';
    field $provider          : param : reader = 'xeno';
    field $abi_key           : param : reader = undef;
    field $digest            : param : reader = undef;
    field $xeno_hash         : param : reader = undef;
    field $commit            : param : reader = undef;
    field $prefix            : param : reader = undef;
    field $bin_dirs          : param = [];
    field $include_dirs      : param = [];
    field $lib_dirs          : param = [];
    field $pkgconfig_dirs    : param = [];
    field $cmake_prefix_dirs : param = [];
    field $cflags            : param = [];
    field $defines           : param = [];
    field $ldflags           : param = [];
    field $frameworks        : param = [];
    field $libs              : param = [];
    field $shared_libs       : param = [];
    field $static_libs       : param = [];
    field $options           : param = {};
    field $dependencies      : param = [];
    field $env               : param = {};
    field $components        : param = {};
    field $active_components : param = [];
    field $link_groups       : param = [];
    #
    my sub copy_list ( $ref, $field_name ) {
        die "Receipt field '$field_name' must be an ARRAY ref\n" unless ref($ref) eq 'ARRAY';
        return [ map { ref($_) eq 'HASH' ? { $_->%* } : ref($_) eq 'ARRAY' ? [ $_->@* ] : $_ } $ref->@* ];
    }
    my sub copy_components ($ref) {
        die "Receipt field 'components' must be a HASH ref\n" unless ref($ref) eq 'HASH';
        my %copy;
        for my ( $k, $v )( $ref->%* ) {
            die "Component '$k' metadata must be a HASH ref\n" unless ref($v) eq 'HASH';
            $copy{$k} = {
                map {
                    my $val = $v->{$_};
                    $_ => ( ref($val) eq 'ARRAY' ? [ $val->@* ] : ref($val) eq 'HASH' ? { $val->%* } : $val )
                } keys $v->%*
            };
        }
        return \%copy;
    }
    my sub copy_env ($ref) {
        die "Receipt field 'env' must be a HASH ref\n" unless ref($ref) eq 'HASH';
        return {
            map {
                my $v = $ref->{$_};
                $_ => ( ref($v) eq 'ARRAY' ? [ $v->@* ] : $v )
            } keys $ref->%*
        };
    }
    my sub is_apple_os ($os) {
        return lc( $os // '' ) =~ /\A(?:darwin|macosx|macos|ios|iphoneos|watchos|tvos)\z/;
    }
    my sub infer_os_from_abi ($abi) {
        return undef unless defined $abi && $abi ne '';
        if ( $abi =~ /\b(MSWin32|windows|win32|win64|mingw|msys|darwin|macosx|macos|ios|iphoneos|linux|freebsd|openbsd|netbsd|android)\b/i ) {
            return lc($1);
        }
        return undef;
    }
    my sub static_archive_stem ($path) {
        my $base = $path;
        $base =~ s{\A.*[\\/]}{};
        $base =~ s/\.(?:a|lib)\z//i;
        $base =~ s/\Alib//;
        return lc($base);
    }
    ADJUST {
        die "Unsupported receipt schema_version '$schema_version'\n"
            unless defined $schema_version && $schema_version =~ /\A\d+\z/ && $schema_version >= 1;
        die "Receipt 'name' must be a non-empty string\n" unless defined $name   && $name =~ /\S/;
        die "Invalid receipt kind '$kind'\n"              unless defined $kind   && $VALID_KINDS{$kind};
        die "Invalid receipt source '$source'\n"          unless defined $source && $VALID_SOURCES{$source};
        $authors = copy_list( $authors, 'authors' );
        die "Receipt field 'metadata' must be a HASH ref\n" unless ref($metadata) eq 'HASH';
        $metadata          = { $metadata->%* };
        $provider          = lc($provider) if defined $provider;
        $bin_dirs          = copy_list( $bin_dirs,          'bin_dirs' );
        $include_dirs      = copy_list( $include_dirs,      'include_dirs' );
        $lib_dirs          = copy_list( $lib_dirs,          'lib_dirs' );
        $pkgconfig_dirs    = copy_list( $pkgconfig_dirs,    'pkgconfig_dirs' );
        $cmake_prefix_dirs = copy_list( $cmake_prefix_dirs, 'cmake_prefix_dirs' );
        $cflags            = copy_list( $cflags,            'cflags' );
        $defines           = copy_list( $defines,           'defines' );
        $ldflags           = copy_list( $ldflags,           'ldflags' );
        $frameworks        = copy_list( $frameworks,        'frameworks' );
        $libs              = copy_list( $libs,              'libs' );
        $shared_libs       = copy_list( $shared_libs,       'shared_libs' );
        $static_libs       = copy_list( $static_libs,       'static_libs' );
        $dependencies      = copy_list( $dependencies,      'dependencies' );
        $active_components = copy_list( $active_components, 'active_components' );
        $link_groups       = copy_list( $link_groups,       'link_groups' );
        die "Receipt field 'options' must be a HASH ref\n" unless ref($options) eq 'HASH';
        $options    = { $options->%* };
        $components = copy_components($components);
        $env        = copy_env($env);
    }

    # Array accessors
    method bin_dirs ()          { $bin_dirs->@* }
    method include_dirs ()      { $include_dirs->@* }
    method lib_dirs ()          { $lib_dirs->@* }
    method pkgconfig_dirs ()    { $pkgconfig_dirs->@* }
    method cmake_prefix_dirs () { $cmake_prefix_dirs->@* }
    method cflags ()            { $cflags->@* }
    method defines ()           { $defines->@* }
    method ldflags ()           { $ldflags->@* }
    method frameworks ()        { $frameworks->@* }
    method libs ()              { $libs->@* }
    method shared_libs ()       { $shared_libs->@* }
    method static_libs ()       { $static_libs->@* }
    method dependencies ()      { $dependencies->@* }
    method authors ()           { $authors->@* }
    method link_groups ()       { $link_groups->@* }

    # Hash accessors
    method options ()  { +{ $options->%* } }
    method env ()      { copy_env($env) }
    method metadata () { +{ $metadata->%* } }

    # FFI helpers
    method ffi_libs ()           { $shared_libs->@* }
    method primary_shared_lib () { $shared_libs->[0] }

    # Compiler / linker projections
    method cflags_list (%opts) {
        my $msvc     = $opts{msvc}     // false;
        my $external = $opts{external} // false;
        my @flags;
        for my $dir ( $include_dirs->@* ) {
            if ($msvc) {
                push @flags, $external ? "/external:I$dir" : "/I$dir";
            }
            else {
                push @flags, $external ? "-isystem$dir" : "-I$dir";
            }
        }
        for my $def ( $defines->@* ) {
            if ( $def =~ /\A[-\/]D(.+)\z/i ) {
                push @flags, ( $msvc ? '/D' : '-D' ) . $1;
            }
            else {
                push @flags, ( $msvc ? "/D$def" : "-D$def" );
            }
        }
        push @flags, $cflags->@*;
        return @flags;
    }

    method cflags_string (%opts) {
        join ' ', map { Xeno::Util::quote_flag($_) } $self->cflags_list(%opts);
    }

    method ldflags_list (%opts) {
        my $msvc   = $opts{msvc}   // false;
        my $static = $opts{static} // false;
        my $raw_os = $opts{os}     // infer_os_from_abi($abi_key) // $^O;
        my $os     = lc($raw_os);
        my $rpath  = $opts{rpath} // ( $source eq 'sandbox' && !$msvc && !$static && !Xeno::Util::is_windows_os($os) );
        my @flags;
        for my $dir ( $lib_dirs->@* ) {
            push @flags, ( $msvc ? "/LIBPATH:$dir" : "-L$dir" );
            push @flags, "-Wl,-rpath,$dir" if $rpath;
        }
        push @flags, $ldflags->@*;
        if ( !$msvc && is_apple_os($os) ) {
            for my $fw ( $frameworks->@* ) {
                if ( $fw =~ /\A-/ ) {
                    push @flags, $fw;
                }
                else {
                    push @flags, '-framework', $fw;
                }
            }
        }
        return @flags;
    }

    method libs_list (%opts) {
        my $msvc   = $opts{msvc}   // false;
        my $static = $opts{static} // false;
        my @out;
        my %covered;
        if ( $static && $static_libs->@* ) {
            push @out, $static_libs->@*;
            %covered = map { static_archive_stem($_) => true } $static_libs->@*;
        }
        for my $lib ( $libs->@* ) {
            if ( $lib =~ /\A-(?!l.)/ || $lib =~ m{[\\/]} ) {
                my $stem = static_archive_stem($lib);
                next if $covered{$stem};
                push @out, $lib;
                next;
            }
            ( my $short = $lib )   =~ s/\A-l//;
            ( my $stem  = $short ) =~ s/\.(?:a|lib)\z//i;
            $stem =~ s/\Alib//;
            next if $covered{ lc($stem) };
            push @out, $msvc ? ( $short =~ /\.lib\z/i ? $short : $short . '.lib' ) : '-l' . $short;
        }
        if ( $link_groups->@* ) {
            my $raw_os     = $opts{os} // infer_os_from_abi($abi_key) // $^O;
            my $use_gnu_lg = !$msvc && !is_apple_os($raw_os);
            for my $grp ( $link_groups->@* ) {
                my @gitems = ref($grp) eq 'ARRAY' ? @$grp : ($grp);
                next unless @gitems;
                my @gflags = map {
                    ( my $s = $_ ) =~ s/\A-l//;
                    $msvc ? ( $s =~ /\.lib\z/i ? $s : "$s.lib" ) : "-l$s";
                } @gitems;
                if ($use_gnu_lg) {
                    push @out, '-Wl,--start-group', @gflags, '-Wl,--end-group';
                }
                else {
                    push @out, @gflags;
                }
            }
        }
        return @out;
    }
    method link_flags_list (%opts) { ( $self->ldflags_list(%opts), $self->libs_list(%opts) ) }

    method libs_string (%opts) {
        join ' ', map { Xeno::Util::quote_flag($_) } $self->link_flags_list(%opts);
    }

    # ExtUtils::MakeMaker / XS helper
    method xs_args (%opts) {
        if ( delete $opts{otherldflags} ) {
            my $libs_str  = $self->libs_string( %opts, rpath => false );
            my $other_str = $self->otherldflags_string(%opts);
            return (
                INC => $self->cflags_string(%opts),
                LIBS => [ length($libs_str) ? ($libs_str) : () ],
                ( length($other_str) ? ( dynamic_lib => { OTHERLDFLAGS => $other_str } ) : () )
            );
        }
        my $libs_str = $self->libs_string(%opts);
        return ( INC => $self->cflags_string(%opts), LIBS => [ length($libs_str) ? ($libs_str) : () ] );
    }

    method otherldflags_string (%opts) {
        my @extra = grep { /\A-Wl,/ || /\A-framework\z/ || /\A[^-]/ && !/\.(?:a|lib)\z/i } $self->ldflags_list(%opts);

        # Preserve '-framework Name' pairs cleanly
        my @all = $self->ldflags_list(%opts);
        my @out;
        for ( my $i = 0; $i < @all; $i++ ) {
            if ( $all[$i] eq '-framework' && $i + 1 < @all ) {
                push @out, $all[$i], $all[ ++$i ];
            }
            elsif ( $all[$i] =~ /\A-L/ || $all[$i] =~ /\A\/LIBPATH:/i ) {
                next;
            }
            else {
                push @out, $all[$i];
            }
        }
        return join ' ', map { Xeno::Util::quote_flag($_) } @out;
    }

    # Module::Build helper
    method mb_args (%opts) {
        my $msvc = $opts{msvc} // false;
        my @defs = map {
            if   ($msvc) { /\A[-\/]D(.+)\z/i ? "/D$1" : "/D$_" }
            else         { /\A[-\/]D(.+)\z/i ? "-D$1" : "-D$_" }
        } $defines->@*;
        return (
            include_dirs         => [ $include_dirs->@* ],
            extra_compiler_flags => [ @defs, $cflags->@* ],
            extra_linker_flags   => [ $self->link_flags_list(%opts) ]
        );
    }

    # Runtime environment merger (non-destructive; returns a new hashref)
    method build_env ( $base = \%ENV, %opts ) {
        my $os     = lc( $opts{os} // $^O );
        my $sep    = $opts{path_sep} // ( Xeno::Util::is_windows_os($os) ? ';' : $Config{path_sep} );
        my %merged = $base->%*;
        my sub prepend_path ( $var, @dirs ) {
            return unless @dirs;
            my @cur = defined( $merged{$var} ) && $merged{$var} ne '' ? split( /\Q$sep\E/, $merged{$var} ) : ();
            $merged{$var} = join( $sep, Xeno::Util::dedup_first( @dirs, @cur ) );
        }
        my $is_dll_os = Xeno::Util::is_windows_os($os) || $os eq 'cygwin' || $os eq 'msys';
        prepend_path( 'PATH', $bin_dirs->@*, ( $is_dll_os ? $lib_dirs->@* : () ) );
        if ( is_apple_os($os) && $os !~ /ios|watchos|tvos/ ) {
            prepend_path( 'DYLD_LIBRARY_PATH', $lib_dirs->@* );
        }
        elsif ( !Xeno::Util::is_windows_os($os) ) {
            prepend_path( 'LD_LIBRARY_PATH', $lib_dirs->@* );
        }
        prepend_path( 'PKG_CONFIG_PATH',   $pkgconfig_dirs->@* );
        prepend_path( 'CMAKE_PREFIX_PATH', $cmake_prefix_dirs->@* );
        for my ( $k, $v )( $env->%* ) {
            if ( ref($v) eq 'ARRAY' ) {
                prepend_path( $k, $v->@* );
            }
            else {
                $merged{$k} = $v;
            }
        }
        return \%merged;
    }

    method env_var ($k) {
        return undef unless defined $k && exists $env->{$k};
        my $v = $env->{$k};
        return ref($v) eq 'ARRAY' ? [ $v->@* ] : $v;
    }

    # Merge this receipt with its transitive dependencies (dependent-first link order)
    method combine (@deps) {
        for my $d (@deps) {
            die "combine() expects Xeno::Receipt instances\n" unless $d isa Xeno::Receipt;
        }
        my @chain = ( $self, @deps );

        # Merge env: scalars from deps overridden by $self; arrays concatenated & deduped ($self first)
        my %merged_env;
        for my $r ( reverse @chain ) {
            my $re = $r->env;
            for my ( $k, $v )( $re->%* ) {
                if ( ref($v) eq 'ARRAY' ) {
                    my @existing = ref( $merged_env{$k} ) eq 'ARRAY' ? $merged_env{$k}->@* : ();
                    $merged_env{$k} = [ Xeno::Util::dedup_first( $v->@*, @existing ) ];
                }
                else {
                    $merged_env{$k} = $v;
                }
            }
        }
        return __CLASS__->new(
            schema_version    => $schema_version,
            name              => $name,
            version           => $version,
            description       => $description,
            homepage          => $homepage,
            license           => $license,
            authors           => [ $authors->@* ],
            metadata          => +{ $metadata->%* },
            kind              => $kind,
            source            => $source,
            provider          => $provider,
            abi_key           => $abi_key,
            digest            => $digest,
            xeno_hash         => $xeno_hash,
            commit            => $commit,
            prefix            => $prefix,
            bin_dirs          => [ Xeno::Util::dedup_first( map { $_->bin_dirs } @chain ) ],
            include_dirs      => [ Xeno::Util::dedup_first( map { $_->include_dirs } @chain ) ],
            lib_dirs          => [ Xeno::Util::dedup_first( map { $_->lib_dirs } @chain ) ],
            pkgconfig_dirs    => [ Xeno::Util::dedup_first( map { $_->pkgconfig_dirs } @chain ) ],
            cmake_prefix_dirs => [ Xeno::Util::dedup_first( map { $_->cmake_prefix_dirs } @chain ) ],
            cflags            => [ Xeno::Util::dedup_first( map { $_->cflags } @chain ) ],
            defines           => [ Xeno::Util::dedup_first( map { $_->defines } @chain ) ],
            ldflags           => [ Xeno::Util::dedup_first( map { $_->ldflags } @chain ) ],
            frameworks        => [ Xeno::Util::dedup_first( map { $_->frameworks } @chain ) ],
            libs              => [ Xeno::Util::dedup_last( map { $_->libs } @chain ) ],
            shared_libs       => [ Xeno::Util::dedup_first( map { $_->shared_libs } @chain ) ],
            static_libs       => [ Xeno::Util::dedup_last( map { $_->static_libs } @chain ) ],
            options           => $options,
            dependencies      => $dependencies,
            env               => \%merged_env,
            components        => $components,
            link_groups       => [ map { ref($_) eq 'ARRAY' ? [ $_->@* ] : $_ } map { $_->link_groups } @chain ],
            active_components => $active_components
        );
    }

    method to_hash () {
        return {
            schema_version    => int($schema_version),
            name              => $name,
            version           => $version,
            description       => $description,
            homepage          => $homepage,
            license           => $license,
            authors           => [ $authors->@* ],
            metadata          => +{ $metadata->%* },
            kind              => $kind,
            source            => $source,
            provider          => $provider,
            abi_key           => $abi_key,
            digest            => $digest,
            xeno_hash         => $xeno_hash,
            commit            => $commit,
            prefix            => $prefix,
            bin_dirs          => [ $bin_dirs->@* ],
            include_dirs      => [ $include_dirs->@* ],
            lib_dirs          => [ $lib_dirs->@* ],
            pkgconfig_dirs    => [ $pkgconfig_dirs->@* ],
            cmake_prefix_dirs => [ $cmake_prefix_dirs->@* ],
            cflags            => [ $cflags->@* ],
            defines           => [ $defines->@* ],
            ldflags           => [ $ldflags->@* ],
            frameworks        => [ $frameworks->@* ],
            libs              => [ $libs->@* ],
            shared_libs       => [ $shared_libs->@* ],
            static_libs       => [ $static_libs->@* ],
            options           => +{ $options->%* },
            dependencies      => [ $dependencies->@* ],
            env               => $self->env,
            components        => copy_components($components),
            link_groups       => [ map { ref($_) eq 'ARRAY' ? [ $_->@* ] : $_ } $link_groups->@* ],
            active_components => [ $active_components->@* ]
        };
    }

    method to_json (%opts) {
        return Xeno::Util::encode_json( $self->to_hash, pretty => $opts{pretty} // false, utf8 => true );
    }

    sub from_hash ( $class, $hash ) {
        die "Receipt data must be a HASH ref\n" unless ref($hash) eq 'HASH';
        return $class->new( $hash->%* );
    }

    sub from_json ( $class, $json_bytes ) {
        return $class->from_hash( Xeno::Util::decode_json( $json_bytes, utf8 => true ) );
    }

    method write_file ($path) {
        return Xeno::Util::write_bytes( $path, $self->to_json( pretty => true ) );
    }

    sub read_file ( $class, $path ) {
        return $class->from_json( Xeno::Util::read_bytes($path) );
    }
    method components ()        { copy_components($components)->%* }
    method has_components ()    { scalar( keys $components->%* ) > 0 }
    method active_components () { $active_components->@* }

    method for_components (@names) {
        return $self unless @names && keys $components->%*;

        # Topological DFS so dependents always precede their 'requires' in linker order
        my ( %visited, %visiting, @post_order );
        my $visit;
        $visit = sub ($cn) {
            return if $visited{$cn} || $visiting{$cn};
            my $cinfo = $components->{$cn};
            die "Component '$cn' not found in package '$name'\n" unless defined $cinfo;
            $visiting{$cn} = true;
            for my $req ( ( $cinfo->{requires} // [] )->@* ) {
                $visit->($req);
            }
            delete $visiting{$cn};
            $visited{$cn} = true;
            push @post_order, $cn;
        };
        $visit->($_) for @names;
        my @ordered = reverse @post_order;
        my ( @proj_libs, @proj_def, @proj_inc, @proj_lib_dirs, @proj_fw );
        for my $cn (@ordered) {
            my $cinfo = $components->{$cn};
            push @proj_libs,     ( $cinfo->{links}        // [] )->@*;
            push @proj_def,      ( $cinfo->{defines}      // [] )->@*;
            push @proj_inc,      ( $cinfo->{include_dirs} // [] )->@*;
            push @proj_lib_dirs, ( $cinfo->{lib_dirs}     // [] )->@*;
            push @proj_fw,       ( $cinfo->{frameworks}   // [] )->@*;
        }
        my @uniq_libs     = Xeno::Util::dedup_last(@proj_libs);
        my @uniq_def      = Xeno::Util::dedup_first( @proj_def, $defines->@* );
        my @uniq_inc      = Xeno::Util::dedup_first(@proj_inc);
        my @uniq_lib_dirs = Xeno::Util::dedup_first(@proj_lib_dirs);
        my @uniq_fw       = Xeno::Util::dedup_first( @proj_fw, $frameworks->@* );
        return __CLASS__->new(
            schema_version    => $schema_version,
            name              => $name,
            version           => $version,
            description       => $description,
            homepage          => $homepage,
            license           => $license,
            authors           => [ $authors->@* ],
            metadata          => +{ $metadata->%* },
            kind              => $kind,
            source            => $source,
            provider          => $provider,
            abi_key           => $abi_key,
            digest            => $digest,
            xeno_hash         => $xeno_hash,
            commit            => $commit,
            prefix            => $prefix,
            bin_dirs          => [ $bin_dirs->@* ],
            include_dirs      => [ @uniq_inc      ? @uniq_inc      : $include_dirs->@* ],
            lib_dirs          => [ @uniq_lib_dirs ? @uniq_lib_dirs : $lib_dirs->@* ],
            pkgconfig_dirs    => [ $pkgconfig_dirs->@* ],
            cmake_prefix_dirs => [ $cmake_prefix_dirs->@* ],
            cflags            => [ $cflags->@* ],
            defines           => \@uniq_def,
            ldflags           => [ $ldflags->@* ],
            frameworks        => \@uniq_fw,
            libs              => [ @uniq_libs ? @uniq_libs : $libs->@* ],
            shared_libs       => [ $shared_libs->@* ],
            static_libs       => [ $static_libs->@* ],
            options           => $options,
            dependencies      => $dependencies,
            env               => $env,
            components        => $components,
            link_groups       => [ map { ref($_) eq 'ARRAY' ? [ $_->@* ] : $_ } $link_groups->@* ],
            active_components => [ sort keys %visited ]
        );
    }
};
#
1;
