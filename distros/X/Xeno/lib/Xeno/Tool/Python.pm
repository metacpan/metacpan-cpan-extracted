use v5.40;
use experimental qw[class builtin];
#
class Xeno::Tool::Python v0.0.3 {
    use Xeno::Util;
    #
    method python_bin ($ctx) {
        if ( my $py = $ctx->tool_bin('python') ) {
            return $py;
        }
        return $ctx->is_windows ? ( $ctx->find_tool('python') // 'python' ) :
            ( $ctx->find_tool('python3') // $ctx->find_tool('python') // 'python3' );
    }

    method _capture ( $ctx, $py, @args ) {
        local %ENV = %{ $ctx->env };
        return Xeno::Util::capture_cmd( $py, @args );
    }

    method platform ( $ctx, $py = undef ) {
        $py //= $self->python_bin($ctx);
        my ( $out, $rc ) = $self->_capture( $ctx, $py, '-c', 'import sys; print(sys.platform)' );
        return undef unless $rc == 0 && defined $out;
        $out =~ s/\s+\z//;
        return $out;
    }

    method is_windows_python ( $ctx, $py = undef ) {
        $py //= $self->python_bin($ctx);
        return false unless $^O eq 'cygwin';
        my $plat = $self->platform( $ctx, $py ) // '';
        return $plat =~ /\Awin32\z/i ? true : false;
    }

    method purelib ( $ctx, $py = undef ) {
        $py //= $self->python_bin($ctx);
        my ( $out, $rc ) = $self->_capture( $ctx, $py, '-c', 'import sysconfig; print(sysconfig.get_path("purelib"))' );
        return '' unless $rc == 0 && defined $out;
        $out =~ s/\s+\z//;
        return $out;
    }

    method path_for_python ( $path, $is_win_py ) {
        return $path unless $is_win_py && defined $path && $^O eq 'cygwin';
        return Cygwin::posix_to_win_path($path);
    }

    method path_sep ($is_win_py) {
        return $is_win_py ? ';' : ( Xeno::Util::is_windows_os($^O) ? ';' : ':' );
    }

    method pip_install ( $ctx, $target_dir, @args ) {
        my $py        = $self->python_bin($ctx);
        my $is_win_py = $self->is_windows_python( $ctx, $py );
        my $purelib   = $self->purelib( $ctx, $py );
        my $tgt       = $self->path_for_python( $target_dir, $is_win_py );
        my $sep       = $self->path_sep($is_win_py);
        my @pp        = grep { defined && $_ ne '' } ( $purelib, $tgt );
        $ctx->set_env( 'PYTHONPATH', join( $sep, Xeno::Util::dedup_first(@pp) ) ) if @pp;
        @args = ('.') unless @args;
        return $ctx->run_src( $py, '-m', 'pip', 'install', '--target=' . $tgt, @args );
    }
};
#
1;
