use v5.40;
use experimental qw[class builtin];
#
class Xeno::Tool::Xmake v0.0.3 {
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

    method xmake_bin ($ctx) {
        return $ctx->tool_bin('xmake') // 'xmake';
    }

    method _src_root ( $ctx, %opts ) {
        return defined $opts{subdir} ? File::Spec->catdir( $ctx->src_dir, $opts{subdir} ) : $ctx->src_dir;
    }

    method configure ( $ctx, $driver_args = undef, %opts ) {
        $ctx = ctx_with_env_flags( $ctx, %opts );
        $ctx = $ctx->_with_msvc_env() unless $ctx->cmd_runner;
        my $abi  = $ctx->abi;
        my $mode = $ctx->is_debug  ? 'debug'  : 'release';
        my $kind = $ctx->is_shared ? 'shared' : 'static';
        my @cfg  = ( $self->xmake_bin($ctx), 'f', '-y', '-p', $abi->xrepo_plat, '-a', $abi->xrepo_arch, '-m', $mode, '-k', $kind );
        push @cfg, '--sdk=' . $abi->sysroot if defined $abi->sysroot;
        push @cfg, eval_driver_args( $driver_args, $ctx ), norm_opt_list( $opts{configs} );
        return $ctx->run_in( $self->_src_root( $ctx, %opts ), @cfg );
    }

    method build ( $ctx, %opts ) {
        return $ctx->run_in( $self->_src_root( $ctx, %opts ), $self->xmake_bin($ctx), '-j', ( $opts{jobs} // $ctx->jobs ) );
    }

    method install ( $ctx, %opts ) {
        return $ctx->run_in( $self->_src_root( $ctx, %opts ), $self->xmake_bin($ctx), 'install', '-y', '-o', $ctx->stage_dir );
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
