use v5.40;
use experimental qw[class builtin];
#
class Xeno::Tool::Autotools v0.0.3 {
    use File::Basename qw[basename dirname];
    use File::Find;
    use File::Path qw[make_path];
    use File::Spec;
    use Xeno::Tool::Make;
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

    method _prepare_ctx ( $ctx, %opts ) {
        $ctx = ctx_with_env_flags( $ctx, %opts );
        my $caps;
        if ( !$ctx->cmd_runner ) {
            require Xeno::Capabilities;
            $caps = Xeno::Capabilities->new( host_abi => $ctx->host_abi, env => $ctx->env );
            $ctx  = $ctx->_with_msvc_env($caps);
            $ctx  = $ctx->_with_zig_cc($caps);
        }
        if ( $ctx->is_windows && ( $ctx->abi->compiler // '' ) eq 'clang' ) {
            my $mp = $ENV{MINGW_PREFIX};
            if ( defined($mp) && $mp ne '' ) {
                my $mbin = File::Spec->catdir( $mp, 'bin' );
                $ctx->prepend_env_path( 'PATH', $mbin ) if -d $mbin;
            }
            if ( my $clang = $ctx->find_tool('clang') ) {
                $ctx->prepend_env_path( 'PATH', dirname($clang) );
                $ctx->set_env( 'CC',  'clang' ) unless defined $ctx->env->{CC};
                $ctx->set_env( 'CXX', 'clang++' ) if !defined( $ctx->env->{CXX} ) && defined( $ctx->find_tool('clang++') );
            }
        }
        my $sh         = $ctx->find_tool('sh') // ( defined($caps) ? $caps->sh_bin : undef ) // ( $ctx->is_windows ? 'sh' : '/bin/sh' );
        my $sh_arg     = $sh;
        my $has_win_sh = false;
        if ( $ctx->host_abi->is_windows && defined($sh) && $sh =~ m{[/\\]} ) {
            my $sh_dir      = dirname($sh);
            my $usr_bin     = File::Spec->catdir( dirname($sh_dir), 'usr', 'bin' );
            my @sh_dirs     = grep { -d $_ } Xeno::Util::dedup_first( $sh_dir, $usr_bin );
            my $no_space_sh = Xeno::Util::win_short_path($sh);
            $no_space_sh =~ s{\\}{/}g;
            $sh_arg = $no_space_sh;
            unshift @sh_dirs, dirname($no_space_sh) if $no_space_sh !~ /\s/;
            if (@sh_dirs) {
                $has_win_sh = true;
                my $has_real_rm = grep { -f File::Spec->catfile( $_, 'rm.exe' ) } @sh_dirs;
                my @cur         = defined( $ctx->env->{PATH} ) && $ctx->env->{PATH} ne '' ? split( /;/, $ctx->env->{PATH} ) : ();
                @cur = grep { !-f File::Spec->catfile( $_, 'rm.bat' ) } @cur if $has_real_rm;
                $ctx->set_env( 'PATH', join( ';', Xeno::Util::dedup_first( @cur, @sh_dirs ) ) );
            }
            $ctx->set_env( 'CONFIG_SHELL', $sh_arg );
        }
        my $make     = Xeno::Tool::Make->new->make_bin($ctx);
        my $make_val = $make;
        if ( defined($make) && $make =~ m{[/\\]} ) {
            my $b     = basename($make);
            my $found = Xeno::Util::find_in_env_path( $b, $ctx->env, $ctx->host_abi );
            $make_val = ( defined($found) && lc($found) eq lc($make) ) ? $b : ( $make =~ s{\\}{/}gr );
        }
        $ctx->set_env( 'MAKE', $make_val ) if defined($make_val) && $make_val ne '';
        return ( $ctx, $sh_arg, $has_win_sh, $make, $make_val );
    }

    method _touch_timestamps ($src_root) {
        my $configure = File::Spec->catfile( $src_root, 'configure' );
        return unless -f $configure;
        my $now       = time();
        my $past      = $now - 7200;
        my %generated = map { $_ => true } qw[configure aclocal.m4 config.h.in config.in.h stamp-h.in stamp-h2.in Makefile.in];
        File::Find::find(
            {   no_chdir   => 1,
                preprocess => sub {
                    grep { $_ !~ /\A(?:\.git|\.svn|\.hg)\z/ } @_;
                },
                wanted => sub {
                    my $p = $File::Find::name;
                    return unless -f $p;
                    my $base = basename($p);
                    if ( $generated{$base} ) {
                        utime( $now, $now, $p );
                    }
                    elsif ( $base =~ /\A(?:configure\.ac|configure\.in|Makefile\.am|acinclude\.m4)\z/ ||
                        ( $base =~ /\.m4\z/ && $p =~ m{[/\\]m4[/\\]} ) ) {
                        utime( $past, $past, $p );
                    }
                }
            },
            $src_root
        );
    }

    method _run_dir ( $ctx, %opts ) {
        my $src_meta = ref( $ctx->source ) eq 'HASH' ? $ctx->source : {};
        my $subdir   = $opts{subdir};
        my $src_root = defined $subdir                                ? File::Spec->catdir( $ctx->src_dir, $subdir ) : $ctx->src_dir;
        my $run_dir  = ( $opts{in_source} // $src_meta->{in_source} ) ? $src_root                                    : $ctx->build_dir;
        return ( $src_root, $run_dir );
    }

    method configure ( $ctx, $driver_args = undef, %opts ) {
        my $abi = $ctx->abi;
        my ( $src_root, $run_dir ) = $self->_run_dir( $ctx, %opts );
        my ( $prep_ctx, $sh_arg )  = $self->_prepare_ctx( $ctx, %opts );
        $self->_touch_timestamps($src_root);
        my $configure = File::Spec->catfile( $src_root, 'configure' );
        my $stage_sh  = $prep_ctx->stage_dir;
        my $libdir_sh = File::Spec->catdir( $prep_ctx->stage_dir, 'lib' );
        make_path($run_dir) unless -d $run_dir;
        my $configure_arg = $configure;

        if ( $prep_ctx->host_abi->is_windows ) {
            my $rel = File::Spec->abs2rel( $configure, $run_dir );
            $rel       =~ s{\\}{/}g;
            $stage_sh  =~ s{\\}{/}g;
            $libdir_sh =~ s{\\}{/}g;
            $configure_arg = $rel;
        }
        my @cfg = (
            $sh_arg,
            $configure_arg,
            '--prefix=' . $stage_sh,
            '--libdir=' . $libdir_sh,
            ( $prep_ctx->is_shared ? ( '--enable-shared', '--disable-static' ) : ( '--disable-shared', '--enable-static' ) ),
            (
                ( $prep_ctx->is_windows && $prep_ctx->is_mingw && !$prep_ctx->is_cross ) ?
                    ( '--build=' . $abi->gnu_triple, '--host=' . $abi->gnu_triple ) : ()
            ),
            ( $prep_ctx->is_cross   ? ( '--host=' . $abi->gnu_triple )      : () ),
            ( defined $abi->sysroot ? ( '--with-sysroot=' . $abi->sysroot ) : () ),
            eval_driver_args( $driver_args, $prep_ctx ),
            norm_opt_list( $opts{configs} )
        );
        return $prep_ctx->run_in( $run_dir, @cfg );
    }

    method build ( $ctx, %opts ) {
        my ( undef, $run_dir ) = $self->_run_dir( $ctx, %opts );
        my ( $prep_ctx, $sh_arg, $has_win_sh, $make, $make_val ) = $self->_prepare_ctx( $ctx, %opts );
        my @mk_vars = ( ( defined($make_val) && $make_val ne '' ) ? ("MAKE=$make_val") : () );
        push @mk_vars, "SHELL=$sh_arg" if $prep_ctx->host_abi->is_windows && $has_win_sh;
        return $prep_ctx->run_in( $run_dir, $make, '-j' . ( $opts{jobs} // $prep_ctx->jobs ), @mk_vars );
    }

    method install ( $ctx, %opts ) {
        my ( undef, $run_dir ) = $self->_run_dir( $ctx, %opts );
        my ( $prep_ctx, $sh_arg, $has_win_sh, $make, $make_val ) = $self->_prepare_ctx( $ctx, %opts );
        my @mk_vars = ( ( defined($make_val) && $make_val ne '' ) ? ("MAKE=$make_val") : () );
        push @mk_vars, "SHELL=$sh_arg" if $prep_ctx->host_abi->is_windows && $has_win_sh;
        return $prep_ctx->run_in( $run_dir, $make, 'install', @mk_vars );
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
