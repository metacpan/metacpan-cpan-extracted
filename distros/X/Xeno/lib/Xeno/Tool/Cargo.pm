use v5.40;
use experimental qw[class builtin];
#
class Xeno::Tool::Cargo v0.0.3 {
    use File::Copy qw[copy];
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

    sub rust_triple_for ( $class, $abi ) {
        return undef unless defined $abi;
        my %arch_map = ( x64 => 'x86_64', a64 => 'aarch64', x86 => 'i686', a32 => 'armv7' );
        my $arch     = $arch_map{ $abi->arch } // $abi->arch;
        my $os       = $abi->os;
        my $crt      = $abi->libc // 'gnu';
        return "$arch-unknown-linux-$crt"                                            if $os eq 'linux';
        return ( $crt eq 'msvc' ? "$arch-pc-windows-msvc" : "$arch-pc-windows-gnu" ) if $os eq 'windows';
        return "$arch-apple-darwin"                                                  if $os =~ /\A(?:macosx|darwin)\z/;
        return "$arch-unknown-$os";
    }

    method cargo_bin ($ctx) {
        return $ctx->tool_bin('cargo') // 'cargo';
    }

    method _src_root ( $ctx, %opts ) {
        return defined $opts{subdir} ? File::Spec->catdir( $ctx->src_dir, $opts{subdir} ) : $ctx->src_dir;
    }

    method install ( $ctx, $driver_args = undef, %opts ) {
        my $src_root = $self->_src_root( $ctx, %opts );
        my @extra    = ( eval_driver_args( $driver_args, $ctx ), norm_opt_list( $opts{configs} ) );
        my @cmd      = ( $self->cargo_bin($ctx), 'install', '--path', $src_root, '--root', $ctx->stage_dir, '-j', ( $opts{jobs} // $ctx->jobs ) );
        push @cmd, '--locked' if -f File::Spec->catfile( $src_root, 'Cargo.lock' );
        push @cmd, '--debug'  if $ctx->is_debug;
        push @cmd, '--target', __CLASS__->rust_triple_for( $ctx->abi ) if $ctx->is_cross;
        push @cmd, @extra;
        return $ctx->run(@cmd);
    }

    method cinstall ( $ctx, $driver_args = undef, %opts ) {
        my $src_root = $self->_src_root( $ctx, %opts );
        my @extra    = ( eval_driver_args( $driver_args, $ctx ), norm_opt_list( $opts{configs} ) );
        my @cmd      = ( $self->cargo_bin($ctx), 'cinstall', '--prefix=' . $ctx->stage_dir );
        push @cmd, '--target', __CLASS__->rust_triple_for( $ctx->abi ) if $ctx->is_cross;
        push @cmd, @extra;
        return $ctx->run_in( $src_root, @cmd );
    }

    method build ( $ctx, $driver_args = undef, %opts ) {
        my $src_root = $self->_src_root( $ctx, %opts );
        my @extra    = ( eval_driver_args( $driver_args, $ctx ), norm_opt_list( $opts{configs} ) );
        my @cmd      = ( $self->cargo_bin($ctx), 'build', '--release' );
        push @cmd, '--target', __CLASS__->rust_triple_for( $ctx->abi ) if $ctx->is_cross;
        push @cmd, @extra;
        $ctx->run_in( $src_root, @cmd );
        my $target_dir = $ctx->is_cross ? File::Spec->catdir( $src_root, 'target', __CLASS__->rust_triple_for( $ctx->abi ), 'release' ) :
            File::Spec->catdir( $src_root, 'target', 'release' );
        my $dest_lib = File::Spec->catdir( $ctx->stage_dir, 'lib' );
        make_path($dest_lib);

        if ( opendir my $dh, $target_dir ) {
            for my $f ( sort readdir $dh ) {
                my $p = File::Spec->catfile( $target_dir, $f );
                next unless -f $p;
                copy( $p, File::Spec->catfile( $dest_lib, $f ) ) if $f =~ /\.(?:so(?:\..*)?|dylib|dll|a|lib)\z/i;
            }
            closedir $dh;
        }
        my $inc_dir = File::Spec->catdir( $src_root, 'include' );
        Xeno::Util::copy_tree( $inc_dir, File::Spec->catdir( $ctx->stage_dir, 'include' ) ) if -d $inc_dir;
        return true;
    }

    method run_all ( $ctx, $driver_args = undef, %opts ) {
        my $src_meta = ref( $ctx->source ) eq 'HASH' ? $ctx->source : {};
        return $self->install( $ctx, $driver_args, %opts )  if $ctx->kind eq 'binary';
        return $self->cinstall( $ctx, $driver_args, %opts ) if $src_meta->{cargo_c} || $opts{cargo_c};
        return $self->build( $ctx, $driver_args, %opts );
    }
};
#
1;
