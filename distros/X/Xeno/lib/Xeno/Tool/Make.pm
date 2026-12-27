use v5.40;
use experimental qw[class builtin];
#
class Xeno::Tool::Make v0.0.3 {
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
        return map { defined( $args_spec->{$_} ) && $args_spec->{$_} ne '' ? "$_=$args_spec->{$_}" : $_ } sort keys $args_spec->%*
            if ref($args_spec) eq 'HASH';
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

    method make_bin ($ctx) {
        return $ctx->tool_bin('nmake') // $ctx->tool_bin('make') // 'nmake' if $ctx->is_windows && $ctx->is_msvc;
        my @order = $ctx->is_windows ? qw[make gmake mingw32-make] : $ctx->host_abi->is_bsd ? qw[gmake make] : qw[make gmake];
        for my $cand (@order) {
            my $found = $ctx->tool_bin($cand);
            return $found if defined $found;
        }
        require Xeno::Capabilities;
        my $caps = Xeno::Capabilities->new( host_abi => $ctx->host_abi, env => $ctx->env );
        return $caps->make_bin if defined $caps->make_bin;
        return $ctx->is_windows ? ( $ctx->is_msvc ? 'nmake' : 'mingw32-make' ) : 'make';
    }

    method make ( $ctx, $argv = [], %opts ) {
        my $make    = $self->make_bin($ctx);
        my $src_dir = $opts{dir} // ( defined $opts{subdir} ? File::Spec->catdir( $ctx->src_dir, $opts{subdir} ) : $ctx->src_dir );
        my @cmd     = ($make);
        push @cmd, ( $make =~ /nmake/i ? ( '/F', $opts{makefile} ) : ( '-f', $opts{makefile} ) ) if defined $opts{makefile} && $opts{makefile} ne '';
        push @cmd, 'VERBOSE=1', 'V=1' if $opts{verbose};
        push @cmd, @$argv;
        return $ctx->run_in( $src_dir, @cmd );
    }

    method build ( $ctx, $configs = [], %opts ) {
        my $make = $self->make_bin($ctx);
        my @argv;
        push @argv, '-j' . ( $opts{jobs} // $ctx->jobs ) unless $make =~ /nmake/i;
        if ( ref($configs) eq 'HASH' ) {
            for my $k ( sort keys %$configs ) {
                my $v = $configs->{$k};
                push @argv, defined($v) && $v ne '' ? "$k=$v" : $k;
            }
        }
        elsif ( ref($configs) eq 'ARRAY' ) {
            push @argv, @$configs;
        }
        return $self->make( $ctx, \@argv, %opts );
    }

    method install ( $ctx, $configs = [], %opts ) {
        my @argv = ('install');
        push @argv, 'PREFIX=' . $ctx->stage_dir unless $opts{no_prefix};
        if ( ref($configs) eq 'HASH' ) {
            for my $k ( sort keys %$configs ) {
                my $v = $configs->{$k};
                push @argv, defined($v) && $v ne '' ? "$k=$v" : $k;
            }
        }
        elsif ( ref($configs) eq 'ARRAY' ) {
            push @argv, @$configs;
        }
        return $self->make( $ctx, \@argv, %opts );
    }

    method run_all ( $ctx, $driver_args = undef, %opts ) {
        $ctx = ctx_with_env_flags( $ctx, %opts );
        $ctx = $ctx->_with_msvc_env() unless $ctx->cmd_runner;
        $ctx = $ctx->_with_zig_cc()   unless $ctx->cmd_runner;
        my $src_meta = ref( $ctx->source ) eq 'HASH' ? $ctx->source : {};
        my @extra    = ( eval_driver_args( $driver_args, $ctx ), norm_opt_list( $opts{configs} ) );
        $self->build( $ctx, \@extra, %opts );
        $self->install( $ctx, \@extra, %opts ) unless $src_meta->{no_install} || $opts{no_install};
        return true;
    }
};
#
1;
