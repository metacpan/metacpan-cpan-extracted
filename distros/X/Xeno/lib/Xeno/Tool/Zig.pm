use v5.40;
use experimental qw[class builtin];
#
class Xeno::Tool::Zig v0.0.3 {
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

    sub zig_target_for ( $class, $abi ) {
        return undef unless defined $abi;
        my %arch_map = (
            x64 => 'x86_64',
            a64 => 'aarch64',
            x86 => 'i686',
            a32 => 'arm',
            r64 => 'riscv64',
            r32 => 'riscv32',
            w32 => 'wasm32',
            w64 => 'wasm64'
        );
        my $arch = $arch_map{ $abi->arch } // $abi->arch;
        my $os   = $abi->os;
        my $crt  = $abi->libc // 'gnu';
        return "$arch-linux-$crt"                                              if $os eq 'linux';
        return ( $crt eq 'msvc' ? "$arch-windows-msvc" : "$arch-windows-gnu" ) if $os eq 'windows';
        return "$arch-macos"                                                   if $os =~ /\A(?:macosx|darwin)\z/;
        return "$arch-$os";
    }

    method zig_bin ($ctx) {
        return $ctx->tool_bin('zig') // 'zig';
    }

    method with_zig_cc ( $ctx, $caps = undef, %opts ) {
        return $ctx if defined( $ctx->cmd_runner ) && !defined($caps);
        if ( !defined $caps ) {
            require Xeno::Capabilities;
            $caps = Xeno::Capabilities->new( host_abi => $ctx->host_abi, env => $ctx->env );
        }
        my $cc_info     = $caps->c_compiler;
        my $cxx_info    = $caps->cxx_compiler;
        my $use_zig_c   = !$opts{skip_c}   && ( ( $cc_info->{via}  // '' ) eq 'zig-cc' );
        my $use_zig_cxx = !$opts{skip_cxx} && ( ( $cxx_info->{via} // '' ) eq 'zig-c++' );
        return $ctx unless $use_zig_c || $use_zig_cxx;
        my $shimdir = File::Spec->catdir( $ctx->build_dir, '.xeno-zig-cc' );
        my %env_ov;

        if ( $ctx->host_abi->is_windows ) {
            if ($use_zig_c) {
                my $bat = File::Spec->catfile( $shimdir, 'zig-cc.bat' );
                Xeno::Util::write_bytes( $bat, "\@echo off\r\n\"$cc_info->{tool}\" cc %*\r\n" );
                $env_ov{CC} = $bat;
            }
            if ($use_zig_cxx) {
                my $bat = File::Spec->catfile( $shimdir, 'zig-cxx.bat' );
                Xeno::Util::write_bytes( $bat, "\@echo off\r\n\"$cxx_info->{tool}\" c++ %*\r\n" );
                $env_ov{CXX} = $bat;
            }
        }
        else {
            if ($use_zig_c) {
                my $sh = File::Spec->catfile( $shimdir, 'zig-cc' );
                Xeno::Util::write_bytes( $sh, "#!/bin/sh\nexec \"$cc_info->{tool}\" cc \"\$@\"\n" );
                chmod 0755, $sh;
                $env_ov{CC} = $sh;
            }
            if ($use_zig_cxx) {
                my $sh = File::Spec->catfile( $shimdir, 'zig-cxx' );
                Xeno::Util::write_bytes( $sh, "#!/bin/sh\nexec \"$cxx_info->{tool}\" c++ \"\$@\"\n" );
                chmod 0755, $sh;
                $env_ov{CXX} = $sh;
            }
        }
        return %env_ov ? $ctx->_with_driver_opts( env => \%env_ov ) : $ctx;
    }

    method build ( $ctx, $driver_args = undef, %opts ) {
        my $src_root = defined $opts{subdir} ? File::Spec->catdir( $ctx->src_dir, $opts{subdir} ) : $ctx->src_dir;
        my $opt      = $opts{optimize} // ( $ctx->is_debug ? 'Debug' : 'ReleaseFast' );
        my @cmd      = ( $self->zig_bin($ctx), 'build', '--prefix', $ctx->stage_dir, "-Doptimize=$opt" );
        push @cmd, '-Dtarget=' . __CLASS__->zig_target_for( $ctx->abi ) if $ctx->is_cross;
        push @cmd, eval_driver_args( $driver_args, $ctx ), norm_opt_list( $opts{configs} );
        return $ctx->run_in( $src_root, @cmd );
    }

    method run_all ( $ctx, $driver_args = undef, %opts ) {
        return $self->build( $ctx, $driver_args, %opts );
    }
};
#
1;
