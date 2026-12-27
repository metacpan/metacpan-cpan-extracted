use v5.40;
use experimental qw[class builtin];
#
class Xeno::Tool::Msbuild v0.0.3 {
    use File::Spec;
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

    method msbuild_bin ($ctx) {
        return $ctx->tool_bin('msbuild') // 'msbuild';
    }

    method build ( $ctx, $driver_args = undef, %opts ) {
        $ctx = $ctx->_with_msvc_env() unless $ctx->cmd_runner;
        my $src_meta = ref( $ctx->source ) eq 'HASH' ? $ctx->source                                       : {};
        my $src_root = defined $opts{subdir}         ? File::Spec->catdir( $ctx->src_dir, $opts{subdir} ) : $ctx->src_dir;
        my $cfg      = $opts{build_type} // ( $ctx->is_debug ? 'Debug' : 'Release' );
        my $plat     = $ctx->abi->cmake_arch;
        my @extra    = ( eval_driver_args( $driver_args, $ctx ), norm_opt_list( $opts{configs} ) );
        my $sln      = $opts{project} // $src_meta->{project};
        if ( !defined $sln && opendir( my $dh, $src_root ) ) {
            my @slns = sort grep { /\.sln\z/i && -f File::Spec->catfile( $src_root, $_ ) } readdir($dh);
            closedir($dh);
            $sln = $slns[0] if @slns;
        }
        my @cmd = (
            $self->msbuild_bin($ctx),
            ( defined($sln) ? ($sln) : () ),
            '/m:' . ( $opts{jobs} // $ctx->jobs ),
            "/p:Configuration=$cfg", "/p:Platform=$plat", @extra
        );
        return $ctx->run_in( $src_root, @cmd );
    }

    method run_all ( $ctx, $driver_args = undef, %opts ) {
        return $self->build( $ctx, $driver_args, %opts );
    }
};
#
1;
