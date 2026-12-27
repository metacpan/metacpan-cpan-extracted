use v5.40;
use experimental qw[class builtin];
#
class Xeno::Tool::Git v0.0.3 {
    use File::Spec;
    use Xeno::Util;
    #
    field $git_bin : param : reader = undef;
    field $os      : param : reader = $^O;
    field $offline : param : reader = undef;
    field $_is_win_on_cygwin = false;
    #
    my $TMP_SEQ = 0;
    #
    ADJUST {
        $offline //= ( $ENV{XENO_OFFLINE} ? true : false );
        $git_bin = Xeno::Util::find_bin( 'git', $os ) unless defined $git_bin;
        $git_bin = undef if defined($git_bin) && $git_bin eq '';
        if ( ( $os // '' ) eq 'cygwin' && defined $git_bin ) {
            my ( $ep, $rc ) = Xeno::Util::capture_cmd( $git_bin, '--exec-path' );
            my $win = ( $rc == 0 && defined($ep) && $ep =~ /\A[A-Za-z]:/ );
            if ( !$win ) {
                my ( $ver, $vrc ) = Xeno::Util::capture_cmd( $git_bin, '--version' );
                $win = ( $vrc == 0 && defined($ver) && $ver =~ /\bwindows\b/i );
            }
            $_is_win_on_cygwin = $win ? true : false;
        }
    }
    method available ()            { defined $git_bin && $git_bin ne '' }
    method is_windows_on_cygwin () {$_is_win_on_cygwin}

    method path_for_cmd ($path) {
        return $path unless $_is_win_on_cygwin && defined $path && $^O eq 'cygwin';
        return Cygwin::posix_to_win_path($path);
    }

    method url_for_cmd ($url) {
        return $url unless defined $url;
        my $clean = $url;
        $clean =~ s{\Agit\+([a-z0-9_-]+://.+)}{$1}i;
        if ( $clean !~ m{://} && -d $clean ) {
            my $abs = File::Spec->rel2abs($clean);
            if ($_is_win_on_cygwin) {
                $clean = $self->path_for_cmd($abs);
                $clean =~ s{\\}{/}g;
            }
            else {
                ( my $p = $abs ) =~ s{\\}{/}g;
                $clean = $p =~ m{\A/} ? "file://$p" : "file:///$p";
            }
            return $clean;
        }
        if ( $_is_win_on_cygwin && $clean =~ m{\Afile://(/.*)}i ) {
            my $raw = $1;
            if ( $raw =~ m{\A/([A-Za-z]:.*)} ) {
                $clean = $1;
            }
            else {
                $clean = $self->path_for_cmd($raw);
                $clean =~ s{\\}{/}g;
            }
        }
        return $clean;
    }

    method _cmd ( $dir, @args ) {
        my $bin = $git_bin // die "git binary not found on PATH\n";
        return defined $dir ? ( $bin, '-C', $self->path_for_cmd($dir), @args ) : ( $bin, @args );
    }

    method run ( $dir, @args ) {
        my @cmd = $self->_cmd( $dir, @args );
        my $rc  = system(@cmd);
        die "Failed to execute '$cmd[0]': $!\n" if $rc == -1;
        die "git command failed (exit " . ( $rc >> 8 ) . "): @cmd\n" unless $rc == 0;
        return true;
    }

    method run_checked ( $err_label, $dir, @args ) {
        my @cmd     = $self->_cmd( $dir, @args );
        my $tmp_log = File::Spec->catfile( File::Spec->tmpdir, "xeno_git_$$.tmp." . ( ++$TMP_SEQ ) . '.log' );
        open my $old_out, '>&', \*STDOUT;
        open my $old_err, '>&', \*STDERR;
        open STDOUT,      '>',  File::Spec->devnull;
        open STDERR,      '>',  $tmp_log;
        my $rc = system(@cmd);
        open STDOUT, '>&', $old_out if $old_out;
        open STDERR, '>&', $old_err if $old_err;
        close $old_out if $old_out;
        close $old_err if $old_err;
        my $err_txt = -f $tmp_log ? ( eval { Xeno::Util::read_text($tmp_log) } // '' ) : '';
        unlink $tmp_log if -f $tmp_log;
        return true     if $rc == 0;
        chomp $err_txt;
        die "$err_label" . ( $err_txt ne '' ? ": $err_txt" : '' ) . "\n";
    }

    method capture ( $dir, @args ) {
        return ( '', -1 ) unless defined $git_bin;
        return Xeno::Util::capture_cmd( $self->_cmd( $dir, @args ) );
    }

    method head_commit ($dir) {
        my ( $out, $rc ) = $self->capture( $dir, 'rev-parse', 'HEAD' );
        $out = trim($out) if defined $out;
        return $rc == 0 && defined($out) && $out =~ /\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/i ? $out : undef;
    }

    method checkout ( $url, $dest_dir, %opts ) {
        die "Git URL must be non-empty\n"               unless defined $url      && $url      =~ /\S/;
        die "Destination directory must be non-empty\n" unless defined $dest_dir && $dest_dir =~ /\S/;
        my $is_local = ( $url =~ m{\Afile://}i || -d $url );
        die "Cannot clone remote git repository '$url' in offline mode\n" if ( $opts{offline} // $offline ) && !$is_local;
        my $clean_url  = $self->url_for_cmd($url);
        my $ref        = $opts{ref}        // $opts{commit} // $opts{tag} // $opts{branch};
        my $depth      = $opts{depth}      // 1;
        my $submodules = $opts{submodules} // true;
        Xeno::Util::ensure_dir($dest_dir);
        my $git_dest   = $self->path_for_cmd($dest_dir);
        my @git_cfg    = ( '-c', 'advice.detachedHead=false', '-c', 'core.autocrlf=false' );
        my @base_clone = ( $git_bin // die("git binary not found on PATH\n"), @git_cfg, 'clone', '--quiet', '--depth', $depth );

        if ( defined $ref && $ref ne '' ) {
            my $cloned = false;
            if ( $ref !~ /\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/i ) {
                open my $old_err, '>&', \*STDERR;
                open STDERR,      '>',  File::Spec->devnull;
                $cloned = ( system( @base_clone, '--branch', $ref, $clean_url, $git_dest ) == 0 );
                open STDERR, '>&', $old_err if $old_err;
                close $old_err if $old_err;
            }
            if ( !$cloned ) {
                $self->run( $dest_dir, 'init',   '--quiet' );
                $self->run( $dest_dir, 'config', 'core.autocrlf', 'false' );
                $self->run( $dest_dir, 'remote', 'add',      'origin',  $clean_url );
                $self->run( $dest_dir, 'fetch',  '--quiet',  '--depth', $depth, 'origin', $ref );
                $self->run( $dest_dir, @git_cfg, 'checkout', '--quiet', 'FETCH_HEAD' );
            }
        }
        else {
            $self->run( undef, @git_cfg, 'clone', '--quiet', '--depth', $depth, $clean_url, $git_dest );
        }
        if ( $submodules && -f File::Spec->catfile( $dest_dir, '.gitmodules' ) ) {
            $self->run( $dest_dir, @git_cfg, 'submodule', 'update', '--init', '--recursive', '--depth', $depth );
        }
        return $self->head_commit($dest_dir);
    }
};
#
1;
