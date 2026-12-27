use v5.40;
use experimental qw[class builtin];
#
class Xeno::Tool::Meson v0.0.3 {
    use File::Path qw[make_path];
    use File::Spec;
    use Xeno::Util;
    #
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
    my sub append_env_flags ( $env_href, $var, @flags ) {
        return unless @flags;
        my $cur = $env_href->{$var} // '';
        my $add = join( ' ', @flags );
        $env_href->{$var} = $cur ne '' ? "$cur $add" : $add;
    }
    my sub ctx_with_env_flags ( $ctx, %opts ) {
        my @cflags   = ( $ctx->cflags,   norm_opt_list( $opts{cflags} ),   norm_opt_list( $opts{cxflags} ) );
        my @cxxflags = ( $ctx->cxxflags, norm_opt_list( $opts{cxxflags} ), norm_opt_list( $opts{cxflags} ) );
        my @ldflags  = ( $ctx->ldflags,  norm_opt_list( $opts{ldflags} ) );
        return $ctx unless @cflags || @cxxflags || @ldflags;
        my %e = $ctx->env->%*;
        append_env_flags( \%e, 'CFLAGS',   @cflags );
        append_env_flags( \%e, 'CXXFLAGS', @cxxflags );
        append_env_flags( \%e, 'LDFLAGS',  @ldflags );
        return $ctx->_with_driver_opts( env => \%e );
    }

    method meson_bin ($ctx) {
        return $ctx->tool_bin('meson') // 'meson';
    }

    method write_cross_file ( $ctx, $path ) {
        my $abi     = $ctx->abi;
        my %sys_map = (
            linux     => 'linux',
            windows   => 'windows',
            macosx    => 'darwin',
            iphoneos  => 'darwin',
            freebsd   => 'freebsd',
            openbsd   => 'openbsd',
            netbsd    => 'netbsd',
            dragonfly => 'dragonfly',
            android   => 'android',
            wasm      => 'emscripten'
        );
        my %cpu_map = (
            x64     => 'x86_64',
            a64     => 'aarch64',
            x86     => 'x86',
            a32     => 'arm',
            r64     => 'riscv64',
            r32     => 'riscv32',
            w32     => 'wasm32',
            w64     => 'wasm64',
            ppc64   => 'ppc64',
            ppc64le => 'ppc64',
            s390x   => 's390x',
            sparc64 => 'sparc64'
        );
        my $sys    = $sys_map{ $abi->os }   // $abi->os;
        my $cpu    = $cpu_map{ $abi->arch } // $abi->arch;
        my $endian = $abi->arch =~ /\A(?:ppc64|s390x|sparc64)\z/ ? 'big' : 'little';
        make_path( $ctx->build_dir ) unless -d $ctx->build_dir;
        Xeno::Util::write_bytes( $path, "[host_machine]\nsystem = '$sys'\ncpu_family = '$cpu'\ncpu = '$cpu'\nendian = '$endian'\n" );
        return $path;
    }

    method setup ( $ctx, $driver_args = undef, %opts ) {
        $ctx = ctx_with_env_flags( $ctx, %opts );
        $ctx = $ctx->_with_msvc_env() unless $ctx->cmd_runner;
        $ctx = $ctx->_with_zig_cc()   unless $ctx->cmd_runner;
        my $src_meta   = ref( $ctx->source ) eq 'HASH' ? $ctx->source : {};
        my $subdir     = $opts{subdir};
        my $src_root   = defined $subdir ? File::Spec->catdir( $ctx->src_dir, $subdir ) : $ctx->src_dir;
        my $meson      = $self->meson_bin($ctx);
        my $build_type = $opts{build_type} // ( $ctx->is_debug ? 'debug' : 'release' );
        my $def_lib    = $ctx->is_shared ? 'shared' : 'static';
        my @cfg        = (
            $meson, 'setup', $ctx->build_dir, $src_root, '--prefix=' . $ctx->stage_dir,
            '--libdir=lib', "--buildtype=$build_type", "--default-library=$def_lib"
        );

        if ( $ctx->is_cross ) {
            my $cross_file = $opts{cross_file} // $src_meta->{cross_file} // $ctx->option('cross_file');
            if ( !defined $cross_file ) {
                $cross_file = File::Spec->catfile( $ctx->build_dir, 'xeno-cross.ini' );
                $self->write_cross_file( $ctx, $cross_file );
            }
            push @cfg, "--cross-file=$cross_file";
        }
        push @cfg, eval_driver_args( $driver_args, $ctx ), norm_opt_list( $opts{configs} );
        return $ctx->run(@cfg);
    }

    method compile ( $ctx, %opts ) {
        my $meson = $self->meson_bin($ctx);
        return $ctx->run( $meson, 'compile', '-C', $ctx->build_dir, '-j', ( $opts{jobs} // $ctx->jobs ) );
    }

    method install ( $ctx, %opts ) {
        my $meson = $self->meson_bin($ctx);
        return $ctx->run( $meson, 'install', '-C', $ctx->build_dir );
    }

    method run_all ( $ctx, $driver_args = undef, %opts ) {
        $self->setup( $ctx, $driver_args, %opts );
        $self->compile( $ctx, %opts );
        $self->install( $ctx, %opts );
        return true;
    }
};
#
1;
