use v5.40;
use experimental qw[class builtin];
class Xeno::Tool::Cmake v0.0.3 {
    use File::Spec;
    use Xeno::Util qw[find_in_env_path];
    my sub norm_opt_list ($v) {
        return () unless defined $v;
        return $v->@* if ref($v) eq 'ARRAY';
        return grep { $_ ne '' } split /\s+/, trim($v);
    }
    my sub eval_driver_args ( $args_spec, $ctx ) {
        return () unless defined $args_spec;
        if ( ref($args_spec) eq 'CODE' ) {
            my @res = $args_spec->($ctx);
            return map { ref($_) eq 'ARRAY' ? @$_ : $_ } grep {defined} @res;
        }
        return $args_spec->@* if ref($args_spec) eq 'ARRAY';
        return ()             if ref($args_spec) eq 'HASH';
        return ($args_spec);
    }
    my sub to_cmake_path ( $path, $cmake_bin ) {
        return $path unless defined $path && $path ne '';
        if ( $^O eq 'cygwin' && ( $cmake_bin =~ m{\A/cygdrive/}i || $cmake_bin =~ m{\.exe\z}i ) ) {
            my $win = eval { Cygwin::posix_to_win_path($path) } // $path;
            $win =~ s{\\}{/}g;
            return $win;
        }
        return $path;
    }

    method cmake_bin ($ctx) {
        return '/usr/bin/cmake' if $^O eq 'cygwin' && -x '/usr/bin/cmake';
        return $ctx->tool_bin('cmake') // 'cmake';
    }

    method _maybe_setup_zig_cc ( $ctx, $caps, $extra_args ) {
        return $ctx unless defined $caps;
        return $ctx->_with_zig_cc(
            $caps,
            skip_c   => ( grep {/\A-DCMAKE_C_COMPILER=/} @$extra_args )   ? true : false,
            skip_cxx => ( grep {/\A-DCMAKE_CXX_COMPILER=/} @$extra_args ) ? true : false
        );
    }

    method configure ( $ctx, $driver_args = undef, %opts ) {
        my $abi        = $ctx->abi;
        my $src_meta   = ref( $ctx->source ) eq 'HASH' ? $ctx->source : {};
        my $subdir     = $opts{subdir};
        my $src_root   = defined $subdir ? File::Spec->catdir( $ctx->src_dir, $subdir ) : $ctx->src_dir;
        my $build_type = $opts{build_type} // ( $ctx->is_debug ? 'Debug' : 'Release' );
        my @extra_args = ( eval_driver_args( $driver_args, $ctx ), norm_opt_list( $opts{configs} ) );
        my $caps;
        if ( !$ctx->cmd_runner ) {
            $ctx = $ctx->_with_msvc_env();
            require Xeno::Capabilities;
            $caps = Xeno::Capabilities->new( host_abi => $ctx->host_abi, env => $ctx->env );
            if ( !$caps->has_cmake && !defined( $ctx->tool_bin('cmake') ) ) {
                my @hints = $caps->remediation_for('cmake');
                my $hint  = @hints ? "\nHint: $hints[0]" : '';
                die "Required build tool 'cmake' is not installed or not on PATH$hint\n";
            }
        }
        my $cmake = $self->cmake_bin($ctx);
        if ( $^O eq 'cygwin' && $cmake =~ m{\A/cygdrive/}i ) {
            if ( !grep {/\A-DCMAKE_C_COMPILER=/} @extra_args && defined( my $gcc = find_in_env_path( 'gcc.exe', $ctx->env, $ctx->host_abi ) ) ) {
                push @extra_args, '-DCMAKE_C_COMPILER=' . to_cmake_path( $gcc, $cmake );
            }
            if ( !grep {/\A-DCMAKE_CXX_COMPILER=/} @extra_args && defined( my $gxx = find_in_env_path( 'g++.exe', $ctx->env, $ctx->host_abi ) ) ) {
                push @extra_args, '-DCMAKE_CXX_COMPILER=' . to_cmake_path( $gxx, $cmake );
            }
        }
        my $s_path = to_cmake_path( $src_root,       $cmake );
        my $b_path = to_cmake_path( $ctx->build_dir, $cmake );
        my $p_path = to_cmake_path( $ctx->stage_dir, $cmake );
        my @cfg    = ( $cmake, '-S', $s_path, '-B', $b_path );
        push @cfg, "-DCMAKE_BUILD_TYPE=$build_type"                            unless grep {/\A-DCMAKE_BUILD_TYPE=/} @extra_args;
        push @cfg, "-DCMAKE_INSTALL_PREFIX=$p_path"                            unless grep {/\A-DCMAKE_INSTALL_PREFIX=/} @extra_args;
        push @cfg, '-DCMAKE_INSTALL_LIBDIR=lib'                                unless grep {/\A-DCMAKE_INSTALL_LIBDIR=/} @extra_args;
        push @cfg, '-DBUILD_SHARED_LIBS=' . ( $ctx->is_shared ? 'ON' : 'OFF' ) unless grep {/\A-DBUILD_SHARED_LIBS=/} @extra_args;
        my $gen = $opts{generator} // $src_meta->{cmake_generator} // $ctx->option('cmake_generator')
            // ( $ctx->policy('package.cmake_generator.ninja') ? 'Ninja' : undef );

        if ( !defined $gen && !$ctx->is_cross ) {
            my $msvc_ready
                = !$abi->is_windows                  ||
                $abi->is_mingw                       ||
                defined( $ctx->env->{VSINSTALLDIR} ) ||
                defined( $ctx->env->{CC} )           ||
                defined( find_in_env_path( 'cl', $ctx->env, $ctx->host_abi ) );
            if ( $msvc_ready && defined $ctx->tool_bin('ninja') ) {
                $gen = 'Ninja';
                if ( $abi->is_windows &&
                    !$abi->is_mingw &&
                    !defined( $ctx->env->{CC} ) &&
                    defined( my $cl = find_in_env_path( 'cl', $ctx->env, $ctx->host_abi ) ) ) {
                    push @extra_args, "-DCMAKE_C_COMPILER=$cl" unless grep {/\A-DCMAKE_C_COMPILER=/} @extra_args;
                }
            }
            elsif ( $abi->is_windows && $abi->is_mingw ) {
                $gen = 'MinGW Makefiles';
            }
        }
        if ( defined $gen ) {
            push @cfg, '-G', $gen;
            if ( $gen eq 'MinGW Makefiles' ) {
                push @cfg, '-DCMAKE_SH=CMAKE_SH-NOTFOUND';
                if ( !find_in_env_path( 'mingw32-make', $ctx->env, $ctx->host_abi ) ) {
                    my $gm = $ctx->tool_bin('gmake') // $ctx->tool_bin('make');
                    if ( defined $gm ) {
                        push @cfg, "-DCMAKE_MAKE_PROGRAM=$gm";
                    }
                    elsif ( defined $caps ) {
                        my @hints = $caps->remediation_for('make');
                        my $hint  = @hints ? "\nHint: $hints[0]" : '';
                        die "CMake 'MinGW Makefiles' requires 'mingw32-make', 'gmake', or 'make'$hint\n";
                    }
                }
            }
        }
        elsif ( $abi->is_windows && !$abi->is_mingw ) {
            push @cfg, '-A', $abi->cmake_arch;
        }
        elsif ( defined $caps && !$caps->has_make ) {
            my @hints = $caps->remediation_for(qw[make ninja]);
            my $hint  = @hints ? "\nHint: $hints[0]" : '';
            die "CMake requires either 'ninja' or 'make' to generate a build system$hint\n";
        }
        if ( $ctx->is_cross ) {
            push @cfg, '-DCMAKE_SYSTEM_NAME=' . $abi->cmake_system_name unless grep {/\A-DCMAKE_SYSTEM_NAME=/} @extra_args;
            push @cfg, '-DCMAKE_SYSTEM_PROCESSOR=' . $abi->cmake_arch
                unless ( $abi->is_windows && !$abi->is_mingw ) || grep {/\A-DCMAKE_SYSTEM_PROCESSOR=/} @extra_args;
            push @cfg, '-DCMAKE_SYSROOT=' . $abi->sysroot if defined $abi->sysroot && !grep {/\A-DCMAKE_SYSROOT=/} @extra_args;
        }
        push @cfg, '-DCMAKE_TOOLCHAIN_FILE=' . to_cmake_path( $ctx->option('toolchain_file'), $cmake )
            if defined( $ctx->option('toolchain_file') ) && !grep {/\A-DCMAKE_TOOLCHAIN_FILE=/} @extra_args;
        $ctx = $self->_maybe_setup_zig_cc( $ctx, $caps, \@extra_args );
        if ( defined( my $pic = $ctx->option('pic') ) ) {
            push @cfg, '-DCMAKE_POSITION_INDEPENDENT_CODE=' . ( $pic ? 'ON' : 'OFF' )
                unless grep {/\A-DCMAKE_POSITION_INDEPENDENT_CODE=/} @extra_args;
        }
        if ( $abi->is_windows && !$abi->is_mingw && defined( my $vsr = $ctx->option('vs_runtime') // $ctx->option('runtimes') ) ) {
            my %rt_map = ( mt => 'MultiThreaded', mtd => 'MultiThreadedDebug', md => 'MultiThreadedDLL', mdd => 'MultiThreadedDebugDLL' );
            my $mapped = $rt_map{ lc($vsr) } // $vsr;
            push @cfg, "-DCMAKE_MSVC_RUNTIME_LIBRARY=$mapped" unless grep {/\A-DCMAKE_MSVC_RUNTIME_LIBRARY=/} @extra_args;
        }
        if ( $ctx->option('lto') || $ctx->policy('build.optimization.lto') ) {
            push @cfg, '-DCMAKE_INTERPROCEDURAL_OPTIMIZATION=ON' unless grep {/\A-DCMAKE_INTERPROCEDURAL_OPTIMIZATION=/} @extra_args;
        }
        my @cflags   = ( $ctx->cflags,   norm_opt_list( $opts{cflags} ),   norm_opt_list( $opts{cxflags} ) );
        my @cxxflags = ( $ctx->cxxflags, norm_opt_list( $opts{cxxflags} ), norm_opt_list( $opts{cxflags} ) );
        my @ldflags  = ( $ctx->ldflags,  norm_opt_list( $opts{ldflags} ) );
        if ( $ctx->option('asan') || $ctx->policy('build.sanitizer.address') ) {
            my $asan_flag = ( $abi->is_windows && !$abi->is_mingw ) ? '/fsanitize=address' : '-fsanitize=address';
            push @cflags,   $asan_flag;
            push @cxxflags, $asan_flag;
            push @ldflags,  '-fsanitize=address' unless $abi->is_windows && !$abi->is_mingw;
        }
        my $env_sep      = $ctx->host_abi->is_windows ? ';' : ':';
        my @prefix_paths = grep { defined && $_ ne '' } split /\Q$env_sep\E/, ( $ctx->env->{CMAKE_PREFIX_PATH} // '' );
        if ( !$ctx->is_windows ) {
            my @sys_prefixes = qw[/usr/local /usr/pkg /usr/X11R7 /usr/X11R6];
            push @prefix_paths, grep { -d $_ } @sys_prefixes;
        }
        @prefix_paths = Xeno::Util::dedup_first( map { to_cmake_path( $_, $cmake ) } @prefix_paths );
        push @cfg, '-DCMAKE_PREFIX_PATH=' . join( ';', @prefix_paths )    if @prefix_paths && !grep {/\A-DCMAKE_PREFIX_PATH=/} @extra_args;
        push @cfg, '-DCMAKE_C_FLAGS=' . join( ' ', @cflags )              if @cflags       && !grep {/\A-DCMAKE_C_FLAGS=/} @extra_args;
        push @cfg, '-DCMAKE_CXX_FLAGS=' . join( ' ', @cxxflags )          if @cxxflags     && !grep {/\A-DCMAKE_CXX_FLAGS=/} @extra_args;
        push @cfg, '-DCMAKE_SHARED_LINKER_FLAGS=' . join( ' ', @ldflags ) if @ldflags      && !grep {/\A-DCMAKE_SHARED_LINKER_FLAGS=/} @extra_args;
        push @cfg, '-DCMAKE_EXE_LINKER_FLAGS=' . join( ' ', @ldflags )    if @ldflags      && !grep {/\A-DCMAKE_EXE_LINKER_FLAGS=/} @extra_args;
        push @cfg, @extra_args;
        return $ctx->run(@cfg);
    }

    method build ( $ctx, %opts ) {
        my $build_type = $opts{build_type} // ( $ctx->is_debug ? 'Debug' : 'Release' );
        my $cmake      = $self->cmake_bin($ctx);
        my $b_path     = to_cmake_path( $ctx->build_dir, $cmake );
        return $ctx->run( $cmake, '--build', $b_path, '--config', $build_type, '--parallel', $ctx->jobs );
    }

    method install ( $ctx, %opts ) {
        my $build_type = $opts{build_type} // ( $ctx->is_debug ? 'Debug' : 'Release' );
        my $cmake      = $self->cmake_bin($ctx);
        my $b_path     = to_cmake_path( $ctx->build_dir, $cmake );
        return $ctx->run( $cmake, '--install', $b_path, '--config', $build_type );
    }

    method run_all ( $ctx, $driver_args = undef, %opts ) {
        $self->configure( $ctx, $driver_args, %opts );
        $self->build( $ctx, %opts );
        $self->install( $ctx, %opts );
        return true;
    }
};
#
1;
