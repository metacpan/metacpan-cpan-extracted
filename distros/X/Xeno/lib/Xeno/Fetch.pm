use v5.40;
use experimental qw[class builtin];
class Xeno::Fetch v0.0.3 {
    use Archive::Tar;
    use Digest::SHA;
    use File::Basename qw[basename dirname];
    use File::Copy     qw[copy];
    use File::Spec;
    use File::Path;
    use HTTP::Tiny;
    use IO::Uncompress::Unzip qw[$UnzipError];
    use Xeno::Util            qw[find_bin];
    #
    field $download_dir : param : reader = undef;
    field $user_agent   : param : reader = sprintf( 'Xeno/%s (Perl v%vd; %s) ', ( $Xeno::VERSION // '0.0.1' ), $^V, $^O );
    field $offline      : param : reader = undef;
    field $http_client  : param = undef;
    field $os           : param = $^O;
    field $git_bin      : param : reader = undef;
    field $_git_is_win_on_cygwin = false;
    #
    my $TMP_SEQ = 0;
    my sub default_download_dir () { File::Spec->catdir( Xeno::Util::default_cache_dir(), 'downloads' ) }
    my sub decode_file_uri ( $uri, $target_os = $^O ) {
        my $p = $uri;
        $p =~ s{\Afile://(?:localhost)?}{}i;
        $p =~ s{[?#].*\z}{};
        $p =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/ge;
        $p = $1 if Xeno::Util::is_windows_os($target_os) && $p =~ m{\A/+([A-Za-z]:.*)\z};
        return File::Spec->canonpath($p);
    }
    my sub sanitize_archive_entry ( $raw_path, $strip = 0 ) {
        return undef unless defined $raw_path && $raw_path ne '';
        my $p = $raw_path;
        $p =~ s{\\}{/}g;
        die "Unsafe absolute path in archive: '$raw_path'\n" if $p =~ m{\A/} || $p =~ m{\A[A-Za-z]:};
        my @parts = grep { $_ ne '' && $_ ne '.' } split m{/}, $p;
        for my $seg (@parts) {
            die "Unsafe path traversal '..' in archive: '$raw_path'\n" if $seg eq '..';
        }
        return undef if @parts <= $strip;
        splice @parts, 0, $strip if $strip > 0;
        return File::Spec->catfile(@parts);
    }
    my sub _compile_exclude_re ($pat) {
        return $pat if ref($pat) eq 'Regexp';
        ( my $s = $pat // '' ) =~ s{\\}{/}g;
        $s =~ s{\A/+}{};
        my $re  = '';
        my $len = length($s);
        for ( my $i = 0; $i < $len; $i++ ) {
            my $ch = substr( $s, $i, 1 );
            if ( $ch eq '*' && substr( $s, $i, 2 ) eq '**' ) {
                $re .= '.*';
                $i++;
            }
            elsif ( $ch eq '*' ) {
                $re .= '[^/]*';
            }
            elsif ( $ch eq '?' ) {
                $re .= '[^/]';
            }
            else {
                $re .= quotemeta($ch);
            }
        }
        return qr{\A(?:.*/)?$re(?:/.*)?\z}i;
    }
    my sub _is_excluded ( $raw_path, $rel_path, $exclude_res ) {
        return false unless $exclude_res && @$exclude_res;
        for my $p ( grep { defined && $_ ne '' } ( $raw_path, $rel_path ) ) {
            ( my $norm = $p ) =~ s{\\}{/}g;
            $norm             =~ s{\A\./}{};
            $norm             =~ s{\A/+}{};
            $norm             =~ s{/+\z}{};
            for my $re (@$exclude_res) {
                return true if $norm =~ $re;
            }
        }
        return false;
    }
    my sub detect_format ($archive) {
        my $lc = lc($archive);
        return 'tar.gz'  if $lc =~ /\.(?:tar\.gz|tgz)\z/;
        return 'tar.bz2' if $lc =~ /\.(?:tar\.bz2|tbz2?)\z/;
        return 'tar.xz'  if $lc =~ /\.(?:tar\.xz|txz)\z/;
        return 'tar.zst' if $lc =~ /\.(?:tar\.zst|tzst)\z/;
        return 'tar'     if $lc =~ /\.tar\z/;
        return 'zip'     if $lc =~ /\.zip\z/;
        return '7z'      if $lc =~ /\.7z\z/;
        die "Cannot determine archive format for '$archive'\n";
    }
    ADJUST {
        $download_dir = File::Spec->canonpath( $download_dir // default_download_dir() );
        $offline //= ( $ENV{XENO_OFFLINE} ? true : false );
        $git_bin //= find_bin( 'git', $os );
        if ( $os eq 'cygwin' && defined $git_bin ) {
            my ( $ep, $rc ) = $self->capture_git( undef, '--exec-path' );
            my $win = ( $rc == 0 && $ep =~ /\A[A-Za-z]:/ );
            if ( !$win ) {

                # Some Windows Git builds report a non-drive exec-path but still
                # require Windows-native paths (not Cygwin /tmp/...) for -C/URLs.
                my ( $ver, $vrc ) = $self->capture_git( undef, '--version' );
                $win = ( $vrc == 0 && $ver =~ /\bwindows\b/i );
            }
            $_git_is_win_on_cygwin = $win;
        }
    }

    method _git_path ($p) {
        return $p unless defined $p && $_git_is_win_on_cygwin;
        return Cygwin::posix_to_win_path($p);
    }

    method sha256_file ($file) {
        die "File '$file' does not exist\n" unless defined $file && -f $file;
        return Digest::SHA->new(256)->addfile( $file, 'b' )->hexdigest;
    }

    method verify_sha256 ( $file, $expected ) {
        die "Expected SHA-256 digest must be non-empty\n" unless defined $expected && $expected =~ /\S/;
        my $want   = lc( trim($expected) );
        my $actual = lc( $self->sha256_file($file) );
        if ( $actual ne $want ) {
            die "SHA-256 mismatch for '$file': expected $want, got $actual\n";
        }
        return true;
    }

    method _download_via_os_tool ( $url, $tmp_dest ) {
        if ( my $curl = find_bin( 'curl', $os ) ) {
            my @ca_opts;
            for my $ca ( '/etc/ssl/cert.pem', '/etc/openssl/certs/ca-certificates.crt', '/usr/local/share/certs/ca-root-nss.crt' ) {
                if ( -f $ca ) { push @ca_opts, '--cacert', $ca; last; }
            }
            return true if system( $curl, '-fsSL', @ca_opts, '-o', $tmp_dest, $url ) == 0;
        }
        if ( my $wget = find_bin( 'wget', $os ) ) {
            return true if system( $wget, '-q', '-O', $tmp_dest, $url ) == 0;
        }
        if ( my $fetch = find_bin( 'fetch', $os ) ) {
            return true if system( $fetch, '-q', '-o', $tmp_dest, $url ) == 0;
        }
        if ( $os eq 'openbsd' || $os eq 'netbsd' ) {
            if ( my $ftp = find_bin( 'ftp', $os ) ) {
                return true if system( $ftp, '-Vo', $tmp_dest, $url ) == 0;
            }
        }
        if ( Xeno::Util::is_windows_os($os) ) {
            if ( my $ps = find_bin( 'powershell', $os ) ) {
                ( my $u_esc = $url )      =~ s/'/''/g;
                ( my $d_esc = $tmp_dest ) =~ s/'/''/g;
                return system( $ps, '-NoProfile', '-Command', "Invoke-WebRequest -UseBasicParsing -Uri '$u_esc' -OutFile '$d_esc'" ) == 0;
            }
        }
        return false;
    }

    method download ( $url, $dest, %opts ) {
        die "URL must be non-empty\n"  unless defined $url  && $url  =~ /\S/;
        die "Dest must be non-empty\n" unless defined $dest && $dest =~ /\S/;
        if ( defined $opts{sha256} && -f $dest ) {
            my $ok = false;
            try { $ok = $self->verify_sha256( $dest, $opts{sha256} ) } catch ($e) {
                $ok = false
            }
            return $dest if $ok;
        }
        Xeno::Util::ensure_parent_dir($dest);
        my $tmp = "$dest.tmp.$$." . ( ++$TMP_SEQ );
        try {
            if ( $url =~ m{\Afile://}i || -f $url ) {
                my $src = $url =~ m{\Afile://}i ? decode_file_uri( $url, $os ) : $url;
                die "Local source '$src' does not exist\n" unless -f $src;
                copy( $src, $tmp ) or die "Failed to copy '$src' to '$tmp': $!\n";
            }
            else {
                die "Cannot download '$url' in offline mode\n" if $offline && !defined($http_client);
                my $has_ssl    = eval { require IO::Socket::SSL; 1 };
                my $downloaded = false;
                if ( !$has_ssl && $url =~ /^https:/i && !defined($http_client) ) {
                    $downloaded = $self->_download_via_os_tool( $url, $tmp );
                }
                if ( !$downloaded ) {
                    my $client = $self->client( timeout => 30 );
                    my $res    = $client->mirror( $url, $tmp );
                    if ( !$res->{success} ) {
                        my $is_ssl_gap = ( $res->{status} // 0 ) == 599 &&
                            ( ( $res->{content} // '' ) =~ /IO::Socket::SSL|SSL/i || ( $res->{reason} // '' ) =~ /IO::Socket::SSL|SSL/i );
                        if ( !defined($http_client) && $is_ssl_gap && $self->_download_via_os_tool( $url, $tmp ) ) {

                            # Fallback succeeded
                        }
                        else {
                            my $extra = $is_ssl_gap ? ' (IO::Socket::SSL is missing and no curl/wget/fetch/powershell fallback succeeded)' : '';
                            die "Failed to download '$url': HTTP " . ( $res->{status} // '?' ) . ' ' . ( $res->{reason} // '' ) . "$extra\n";
                        }
                    }
                }
            }
            $self->verify_sha256( $tmp, $opts{sha256} ) if defined $opts{sha256};
            rename $tmp, $dest or die "Failed to finalize download '$dest': $!\n";
        }
        catch ($err) {
            unlink $tmp if -f $tmp;
            die $err;
        }
        return $dest;
    }

    method fetch ( $url, %opts ) {
        my $fname = $opts{filename};
        if ( !defined $fname ) {
            ( my $clean = $url ) =~ s/[?#].*\z//;
            $fname = basename($clean);
            $fname = 'archive.bin' unless defined $fname && $fname =~ /\S/;
        }
        my $prefix = defined $opts{sha256} ? substr( lc( trim( $opts{sha256} ) ), 0, 12 ) . '-' : '';
        my $dest   = File::Spec->catfile( $download_dir, "$prefix$fname" );
        return $self->download( $url, $dest, %opts );
    }

    method is_git_url ($url) {
        return false unless defined $url && $url =~ /\S/;
        return true if $url =~ m{\Agit(?:\+[a-z0-9_-]+)?://}i;
        return true if $url =~ m{\Agit@[^:]+:.+\.git\z}i;
        return true if $url =~ m{\.git\z}i;
        return false;
    }

    method run_git ( $dir, @args ) {
        my $bin = $git_bin // die "git binary not found on PATH\n";
        my @cmd = ( defined $dir ? ( $bin, '-C', $self->_git_path($dir), @args ) : ( $bin, @args ) );
        my $rc  = system(@cmd);
        die "Failed to execute '$bin': $!\n" if $rc == -1;
        die "git command failed (exit " . ( $rc >> 8 ) . "): @cmd\n" unless $rc == 0;
        return true;
    }

    method capture_git ( $dir, @args ) {
        my $bin = $git_bin // return ( '', -1 );
        my @cmd = ( defined $dir ? ( $bin, '-C', $self->_git_path($dir), @args ) : ( $bin, @args ) );
        return Xeno::Util::capture_cmd(@cmd);
    }

    method git_head_commit ($dir) {
        my ( $out, $rc ) = $self->capture_git( $dir, 'rev-parse', 'HEAD' );
        $out = trim($out) if defined $out;
        return $rc == 0 && defined($out) && $out =~ /\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/i ? $out : undef;
    }
    my sub github_archive_url ( $url, $ref = undef ) {
        if ( $url =~ m{\A(?:git\+)?https?://github\.com/([^/]+)/([^/]+?)(?:\.git)?/?\z}i ||
            $url =~ m{\Agit\@github\.com:([^/]+)/([^/]+?)(?:\.git)?\z}i ) {
            my ( $owner, $repo ) = ( $1, $2 );
            my $target = ( defined($ref) && $ref ne '' ) ? $ref : 'HEAD';
            ( my $safe_ref = $target ) =~ s{[^A-Za-z0-9._-]+}{-}g;
            return ( "https://github.com/$owner/$repo/archive/$target.tar.gz", "$owner-$repo-$safe_ref.tar.gz" );
        }
        return ();
    }

    method checkout_git ( $url, $dest_dir, %opts ) {
        die "Git URL must be non-empty\n"               unless defined $url      && $url      =~ /\S/;
        die "Destination directory must be non-empty\n" unless defined $dest_dir && $dest_dir =~ /\S/;
        my $is_local = ( $url =~ m{\Afile://}i || -d $url );
        die "Cannot clone remote git repository '$url' in offline mode\n" if $offline && !$is_local;
        my $clean_url = $url;
        $clean_url =~ s{\Agit\+([a-z0-9_-]+://.+)}{$1}i;
        $clean_url = Xeno::Util::git_url_for_cmd( $clean_url, $_git_is_win_on_cygwin );
        my $ref        = $opts{ref}        // $opts{commit} // $opts{tag} // $opts{branch};
        my $depth      = $opts{depth}      // 1;
        my $submodules = $opts{submodules} // true;

        if ( !defined $git_bin ) {
            if ( !$is_local && ( my ( $gh_tar, $gh_fname ) = github_archive_url( $clean_url, $ref ) ) ) {
                $self->fetch_and_extract( $gh_tar, $dest_dir, filename => $gh_fname, strip_components => 1, format => 'tar.gz' );
                return ( defined($ref) && $ref =~ /\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/i ) ? $ref : undef;
            }
            die "git binary not found on PATH (cannot clone '$url')\n";
        }
        Xeno::Util::ensure_dir($dest_dir);
        my $git_dest   = $self->_git_path($dest_dir);
        my @git_cfg    = ( '-c', 'advice.detachedHead=false', '-c', 'core.autocrlf=false' );
        my @base_clone = ( $git_bin, @git_cfg, 'clone', '--quiet', '--depth', $depth );
        if ( defined $ref && $ref ne '' ) {
            my $cloned = false;

            # Skip --branch probe for full commit SHAs (40-hex SHA-1 / 64-hex SHA-256)
            if ( $ref !~ /\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/i ) {
                open my $old_err, '>&', \*STDERR;
                open STDERR,      '>',  File::Spec->devnull;
                $cloned = ( system( @base_clone, '--branch', $ref, $clean_url, $git_dest ) == 0 );
                open STDERR, '>&', $old_err if $old_err;
                close $old_err if $old_err;
            }
            if ( !$cloned ) {
                $self->run_git( $dest_dir, 'init',   '--quiet' );
                $self->run_git( $dest_dir, 'config', 'core.autocrlf', 'false' );
                $self->run_git( $dest_dir, 'remote', 'add',      'origin',  $clean_url );
                $self->run_git( $dest_dir, 'fetch',  '--quiet',  '--depth', $depth, 'origin', $ref );
                $self->run_git( $dest_dir, @git_cfg, 'checkout', '--quiet', 'FETCH_HEAD' );
            }
        }
        else {
            $self->run_git( undef, @git_cfg, 'clone', '--quiet', '--depth', $depth, $clean_url, $git_dest );
        }
        if ( $submodules && -f File::Spec->catfile( $dest_dir, '.gitmodules' ) ) {
            $self->run_git( $dest_dir, @git_cfg, 'submodule', 'update', '--init', '--recursive', '--depth', $depth );
        }
        return $self->git_head_commit($dest_dir);
    }

    method _extract_tar ( $archive, $dest_dir, $strip, $exclude_res = [] ) {
        my $tar     = Archive::Tar->new;
        my $read_ok = eval { $tar->read($archive) };
        return $self->_extract_external( $archive, $dest_dir, 'tar', $strip, $exclude_res ) unless $read_ok;
        my @extracted;
        for my $entry ( $tar->get_files ) {
            next if _is_excluded( $entry->full_path, undef, $exclude_res );
            my $rel = sanitize_archive_entry( $entry->full_path, $strip );
            next unless defined $rel;
            next if _is_excluded( $entry->full_path, $rel, $exclude_res );
            my $out = File::Spec->catfile( $dest_dir, $rel );
            if ( $entry->is_dir || ( -d $out && !-f $out ) ) {
                Xeno::Util::ensure_dir($out);
            }
            elsif ( $entry->is_symlink ) {
                my $target = $entry->linkname;
                die "Unsafe symlink target '$target' in '$archive'\n"
                    if $target =~ m{\A/} || $target =~ m{\A[A-Za-z]:} || $target =~ m{(?:\A|[/\\])\.\.(?:[/\\]|\z)};
                Xeno::Util::ensure_parent_dir($out);
                if ( !Xeno::Util::is_windows_os($os) ) {
                    unlink $out if -l $out || -e $out;
                    symlink $target, $out or die "Failed to create symlink '$out': $!\n";
                }
                push @extracted, $rel;
            }
            elsif ( $entry->is_file ) {
                next if -d $out;
                Xeno::Util::write_bytes( $out, $entry->get_content );
                if ( !Xeno::Util::is_windows_os($os) && defined $entry->mode ) {
                    chmod( $entry->mode & 0777, $out );
                    utime( $entry->mtime, $entry->mtime, $out ) if defined $entry->mtime;
                }
                push @extracted, $rel;
            }
        }
        return @extracted;
    }
    my sub read_zip_unix_modes ($archive) {
        open my $fh, '<:raw', $archive or return {};
        my $size = -s $fh;
        return {} unless defined $size && $size >= 22;
        my $tail_len = $size < 65557 ? $size : 65557;
        seek $fh, $size - $tail_len, 0 or return {};
        read $fh, my ($tail), $tail_len;
        my $eocd = rindex( $tail, "PK\x05\x06" );
        return {} if $eocd < 0 || $eocd + 22 > length($tail);
        my ( $cd_size, $cd_off ) = unpack( 'VV', substr( $tail, $eocd + 12, 8 ) );
        return {} if $cd_off == 0xFFFFFFFF || $cd_size == 0xFFFFFFFF || $cd_off + $cd_size > $size;
        seek $fh, $cd_off, 0 or return {};
        read $fh, my ($cd), $cd_size;
        close $fh;
        my %modes;
        my $pos = 0;

        while ( $pos + 46 <= length($cd) ) {
            last unless substr( $cd, $pos, 4 ) eq "PK\x01\x02";
            my ( $made_by, $fn_len, $ex_len, $cm_len, $ext_attr ) = unpack( 'vx22vvvx4V', substr( $cd, $pos + 4, 38 ) );
            last if $pos + 46 + $fn_len > length($cd);
            my $name = substr( $cd, $pos + 46, $fn_len );
            my $host = $made_by >> 8;
            if ( $host == 3 || $host == 19 ) {
                my $mode = ( $ext_attr >> 16 ) & 0777;
                $modes{$name} = $mode if $mode;
            }
            $pos += 46 + $fn_len + $ex_len + $cm_len;
        }
        return \%modes;
    }

    method _extract_zip_external ( $archive, $dest_dir, $strip, $exclude_res = [] ) {
        my $has_ex  = $exclude_res && @$exclude_res;
        my $tmp_dir = ( $strip > 0 || $has_ex ) ? "$dest_dir.xeno-zip.$$." . ( ++$TMP_SEQ ) : $dest_dir;
        Xeno::Util::ensure_dir($tmp_dir);
        my $ok = false;
        if ( my $unzip = find_bin( 'unzip', $os ) ) {
            $ok = ( system( $unzip, '-q', '-o', $archive, '-d', $tmp_dir ) == 0 );
        }
        if ( !$ok && ( my $sevenz = find_bin( '7z', $os ) // find_bin( '7za', $os ) ) ) {
            $ok = ( system( $sevenz, 'x', '-y', "-o$tmp_dir", $archive ) == 0 );
        }
        if ( !$ok && ( my $tar = find_bin( 'tar', $os ) ) ) {
            $ok = ( system( $tar, '-xf', $archive, '-C', $tmp_dir ) == 0 );
        }
        if ( !$ok ) {
            File::Path::remove_tree($tmp_dir) if $tmp_dir ne $dest_dir && -d $tmp_dir;
            return undef;
        }
        _strip_and_move( $tmp_dir, $dest_dir, $strip, $exclude_res ) if $tmp_dir ne $dest_dir;
        return ();
    }

    method _extract_zip ( $archive, $dest_dir, $strip, $exclude_res = [] ) {
        my $u = IO::Uncompress::Unzip->new($archive);
        if ( !defined $u ) {
            my $fb = $self->_extract_zip_external( $archive, $dest_dir, $strip, $exclude_res );
            return @$fb if defined $fb;
            die "Failed to open zip archive '$archive': $UnzipError\n";
        }
        my $modes = Xeno::Util::is_windows_os($os) ? {} : read_zip_unix_modes($archive);
        my @extracted;
        my $status = 1;
        my $err_msg;
        while ( $status > 0 ) {
            my $hdr      = $u->getHeaderInfo() // last;
            my $raw_name = $hdr->{Name};
            my $is_dir   = defined($raw_name) && $raw_name =~ m{[\\/]\z};
            if ( !_is_excluded( $raw_name, undef, $exclude_res ) ) {
                my $rel = sanitize_archive_entry( $raw_name, $strip );
                if ( defined $rel && !_is_excluded( $raw_name, $rel, $exclude_res ) ) {
                    my $out = File::Spec->catfile( $dest_dir, $rel );
                    if ($is_dir) {
                        Xeno::Util::ensure_dir($out);
                    }
                    else {
                        Xeno::Util::ensure_parent_dir($out);
                        open my $fh, '>:raw', $out or die "Cannot write '$out': $!\n";
                        my $buf;
                        while (1) {
                            my $n = $u->read( $buf, 65536 );
                            if ( !defined($n) || $n < 0 ) { $err_msg = "Zip read error in '$archive': $UnzipError\n"; last; }
                            last if $n == 0;
                            print {$fh} $buf;
                        }
                        close $fh;
                        last                               if defined $err_msg;
                        chmod( $modes->{$raw_name}, $out ) if !Xeno::Util::is_windows_os($os) && defined $modes->{$raw_name};
                        push @extracted, $rel;
                    }
                }
            }
            $status = $u->nextStream();
            if ( $status < 0 ) { $err_msg = "Zip stream error in '$archive': $UnzipError\n"; last; }
        }
        $u->close();
        if ( defined $err_msg ) {
            my $fb = $self->_extract_zip_external( $archive, $dest_dir, $strip, $exclude_res );
            return @$fb if defined $fb;
            die $err_msg;
        }
        return @extracted;
    }
    my sub _prune_excluded_tree ( $root, $exclude_res, $rel_prefix = '' ) {
        return unless $exclude_res && @$exclude_res && -d $root;
        opendir my $dh, $root or return;
        my @entries = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
        closedir $dh;
        for my $e (@entries) {
            my $abs = File::Spec->catfile( $root, $e );
            my $rel = $rel_prefix eq '' ? $e : "$rel_prefix/$e";
            if ( _is_excluded( $rel, undef, $exclude_res ) ) {
                if   ( -d $abs && !-l $abs ) { File::Path::remove_tree($abs) }
                else                         { unlink $abs }
            }
            elsif ( -d $abs && !-l $abs ) {
                __SUB__->( $abs, $exclude_res, $rel );
            }
        }
    }
    my sub _strip_and_move ( $tmp_dir, $dest_dir, $strip, $exclude_res = [] ) {
        _prune_excluded_tree( $tmp_dir, $exclude_res ) if $exclude_res && @$exclude_res;
        my $cur = $tmp_dir;
        for ( 1 .. $strip ) {
            opendir my $dh, $cur or last;
            my @kids = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
            closedir $dh;
            last unless @kids == 1 && -d File::Spec->catdir( $cur, $kids[0] );
            $cur = File::Spec->catdir( $cur, $kids[0] );
        }
        _prune_excluded_tree( $cur, $exclude_res ) if $exclude_res && @$exclude_res;
        Xeno::Util::merge_move_tree( $cur, $dest_dir );
        File::Path::remove_tree($tmp_dir) if -d $tmp_dir;
    }

    method _extract_external ( $archive, $dest_dir, $format, $strip, $exclude_res = [] ) {
        my $has_ex = $exclude_res && @$exclude_res;
        if ( $format eq 'tar.bz2' || $format eq 'tar.xz' || $format eq 'tar.zst' ) {
            if ( my $tar = find_bin( 'tar', $os ) ) {
                if ($has_ex) {
                    my $tmp_dir = "$dest_dir.xeno-tar.$$." . ( ++$TMP_SEQ );
                    Xeno::Util::ensure_dir($tmp_dir);
                    my $ok = eval {
                        open my $old_err, '>&', \*STDERR;
                        open STDERR,      '>',  File::Spec->devnull;
                        my $rc = system( $tar, '-xf', $archive, '-C', $tmp_dir );
                        open STDERR, '>&', $old_err if $old_err;
                        close $old_err if $old_err;
                        die unless $rc == 0;
                        _strip_and_move( $tmp_dir, $dest_dir, $strip, $exclude_res );
                        1;
                    };
                    File::Path::remove_tree($tmp_dir) if -d $tmp_dir;
                    return ()                         if $ok;
                }
                else {
                    my @cmd = ( $tar, '-xf', $archive, '-C', $dest_dir );
                    push @cmd, "--strip-components=$strip" if $strip > 0;
                    open my $old_err, '>&', \*STDERR;
                    open STDERR,      '>',  File::Spec->devnull;
                    my $rc = system(@cmd);
                    open STDERR, '>&', $old_err if $old_err;
                    close $old_err if $old_err;
                    return ()      if $rc == 0;
                }
            }
            my $decomp = $format eq 'tar.xz' ? find_bin( 'xz', $os ) : $format eq 'tar.zst' ? find_bin( 'zstd', $os ) : find_bin( 'bzip2', $os );
            if ( defined $decomp ) {
                my $tmp_tar = "$dest_dir.xeno.$$." . ( ++$TMP_SEQ ) . '.tar';
                my $ok      = eval {
                    open my $in, '-|', $decomp, '-dc', $archive or die "spawn $decomp failed: $!\n";
                    binmode $in;
                    open my $out, '>:raw', $tmp_tar or die "open $tmp_tar failed: $!\n";
                    my $buf;
                    while ( read( $in, $buf, 65536 ) ) { print {$out} $buf }
                    close $out;
                    close $in or die "$decomp exited non-zero\n";
                    $self->_extract_tar( $tmp_tar, $dest_dir, $strip, $exclude_res );
                    1;
                };
                unlink $tmp_tar if -f $tmp_tar;
                return ()       if $ok;
            }
            if ( $format eq 'tar.xz' && eval { require IO::Uncompress::UnXz; 1 } ) {
                my $tmp_tar = "$dest_dir.xeno.$$." . ( ++$TMP_SEQ ) . '.tar';
                my $ok      = eval {
                    IO::Uncompress::UnXz::unxz( $archive => $tmp_tar ) or die "unxz failed: $IO::Uncompress::UnXz::UnXzError\n";
                    $self->_extract_tar( $tmp_tar, $dest_dir, $strip, $exclude_res );
                    1;
                };
                unlink $tmp_tar if -f $tmp_tar;
                return ()       if $ok;
            }
            if ( $format eq 'tar.bz2' && eval { require IO::Uncompress::Bunzip2; 1 } ) {
                my $tmp_tar = "$dest_dir.xeno.$$." . ( ++$TMP_SEQ ) . '.tar';
                my $ok      = eval {
                    IO::Uncompress::Bunzip2::bunzip2( $archive => $tmp_tar ) or die "bunzip2 failed: $IO::Uncompress::Bunzip2::Bunzip2Error\n";
                    $self->_extract_tar( $tmp_tar, $dest_dir, $strip, $exclude_res );
                    1;
                };
                unlink $tmp_tar if -f $tmp_tar;
                return ()       if $ok;
            }
            if ( my $sevenz = find_bin( '7z', $os ) // find_bin( '7za', $os ) ) {
                my $tmp_dir = "$dest_dir.xeno-7z.$$." . ( ++$TMP_SEQ );
                Xeno::Util::ensure_dir($tmp_dir);
                my $ok = eval {
                    system( $sevenz, 'x', '-y', "-o$tmp_dir", $archive ) == 0 or die;
                    opendir my $dh, $tmp_dir or die;
                    my @items = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
                    closedir $dh;
                    if ( @items == 1 && $items[0] =~ /\.tar\z/i ) {
                        $self->_extract_tar( File::Spec->catfile( $tmp_dir, $items[0] ), $dest_dir, $strip, $exclude_res );
                    }
                    else {
                        _strip_and_move( $tmp_dir, $dest_dir, $strip, $exclude_res );
                    }
                    1;
                };
                File::Path::remove_tree($tmp_dir) if -d $tmp_dir;
                return ()                         if $ok;
            }
            die "Cannot extract '$archive' ($format): no compatible 'tar', decompressor, or '7z' found\n";
        }
        if ( $format eq '7z' ) {
            my $sevenz = find_bin( '7z', $os ) // find_bin( '7za', $os ) // die "Cannot extract '$archive': external '7z' not found\n";
            if ( $strip > 0 || $has_ex ) {
                my $tmp_dir = "$dest_dir.xeno-7z.$$." . ( ++$TMP_SEQ );
                Xeno::Util::ensure_dir($tmp_dir);
                my $ok = eval {
                    system( $sevenz, 'x', '-y', "-o$tmp_dir", $archive ) == 0 or die "7z failed extracting '$archive'\n";
                    _strip_and_move( $tmp_dir, $dest_dir, $strip, $exclude_res );
                    1;
                };
                my $err = $@;
                File::Path::remove_tree($tmp_dir) if -d $tmp_dir;
                die $err unless $ok;
                return ();
            }
            system( $sevenz, 'x', '-y', "-o$dest_dir", $archive ) == 0 or die "7z failed extracting '$archive'\n";
            return ();
        }
        die "Unsupported archive format '$format'\n";
    }

    method extract ( $archive, $dest_dir, %opts ) {
        die "Archive '$archive' does not exist\n"       unless defined $archive  && -f $archive;
        die "Destination directory must be non-empty\n" unless defined $dest_dir && $dest_dir =~ /\S/;
        my $strip       = $opts{strip_components} // 0;
        my $format      = $opts{format}           // detect_format($archive);
        my $raw_ex      = $opts{excludes};
        my @ex_list     = ref($raw_ex) eq 'ARRAY' ? @$raw_ex : defined($raw_ex) ? ($raw_ex) : ();
        my @exclude_res = map { _compile_exclude_re($_) } grep { defined && $_ ne '' } @ex_list;
        Xeno::Util::ensure_dir($dest_dir);
        return $self->_extract_tar( $archive, $dest_dir, $strip, \@exclude_res ) if $format eq 'tar' || $format eq 'tar.gz';
        return $self->_extract_zip( $archive, $dest_dir, $strip, \@exclude_res ) if $format eq 'zip';

        if ( $format eq 'tar.bz2' ) {
            my @res;
            my $ok = eval { @res = $self->_extract_tar( $archive, $dest_dir, $strip, \@exclude_res ); 1 };
            return @res if $ok;
            return $self->_extract_external( $archive, $dest_dir, $format, $strip, \@exclude_res );
        }
        return $self->_extract_external( $archive, $dest_dir, $format, $strip, \@exclude_res );
    }

    method fetch_and_extract ( $url, $dest_dir, %opts ) {
        my $archive = $self->fetch( $url, sha256 => $opts{sha256}, filename => $opts{filename} );
        return $self->extract(
            $archive, $dest_dir,
            strip_components => $opts{strip_components} // 0,
            format           => $opts{format},
            excludes         => $opts{excludes}
        );
    }

    method _get_via_os_tool ($url) {
        if ( my $curl = find_bin( 'curl', $os ) ) {
            my ( $out, $rc ) = Xeno::Util::capture_cmd( $curl, '-fsSL', '-A', $user_agent, $url );
            return ( true, $out ) if $rc == 0;
        }
        if ( my $wget = find_bin( 'wget', $os ) ) {
            my ( $out, $rc ) = Xeno::Util::capture_cmd( $wget, '-q', '-O-', '-U', $user_agent, $url );
            return ( true, $out ) if $rc == 0;
        }
        if ( my $fetch = find_bin( 'fetch', $os ) ) {
            my ( $out, $rc ) = Xeno::Util::capture_cmd( $fetch, '-q', '-o', '-', $url );
            return ( true, $out ) if $rc == 0;
        }
        if ( Xeno::Util::is_windows_os($os) ) {
            if ( my $ps = find_bin( 'powershell', $os ) ) {
                ( my $u_esc = $url ) =~ s/'/''/g;
                my ( $out, $rc )
                    = Xeno::Util::capture_cmd( $ps, '-NoProfile', '-Command', "(Invoke-WebRequest -UseBasicParsing -Uri '$u_esc').Content" );
                return ( true, $out ) if $rc == 0;
            }
        }
        return ( false, undef );
    }

    method client (%opts) {
        return $http_client //= HTTP::Tiny->new( verify_SSL => 1, timeout => ( $opts{timeout} // 30 ), agent => $user_agent );
    }

    method get ( $url, %opts ) {
        die "URL must be non-empty\n" unless defined $url && $url =~ /\S/;
        if ( $offline && !defined($http_client) ) {
            return { success => false, status => 599, reason => 'Offline mode', content => '' } if $opts{soft_offline};
            die "Cannot fetch '$url' in offline mode\n";
        }
        my $has_ssl = eval { require IO::Socket::SSL; 1 };
        if ( !$has_ssl && $url =~ /^https:/i && !defined($http_client) ) {
            my ( $ok, $body ) = $self->_get_via_os_tool($url);
            return { success => true, status => 200, reason => 'OK', content => $body } if $ok;
        }
        my %headers = ( 'User-Agent' => $user_agent, %{ $opts{headers} // {} } );
        my $client  = $self->client(%opts);

        # Support mock clients that only implement get($url) with 2 arguments
        my $res = eval { $client->get( $url, { headers => \%headers } ) };
        if ( my $err = $@ ) {
            if ( $err =~ /Too many arguments/ ) {
                $res = eval { $client->get($url) };
            }
            die $err if !defined $res;
        }
        if ( !$res->{success} ) {
            my $is_ssl_gap = ( $res->{status} // 0 ) == 599 && ( $res->{content} // '' ) =~ /IO::Socket::SSL|SSL/i;
            if ( !defined($http_client) && $is_ssl_gap ) {
                my ( $ok, $body ) = $self->_get_via_os_tool($url);
                return { success => true, status => 200, reason => 'OK', content => $body } if $ok;
            }
        }
        return $res;
    }

    method get_json ( $url, %opts ) {
        my %headers = ( Accept => 'application/json', %{ $opts{headers} // {} } );
        my $res     = $self->get( $url, %opts, headers => \%headers );
        if ( !$res->{success} || !defined $res->{content} || $res->{content} !~ /\S/ ) {
            die "HTTP request failed for '$url': HTTP " . ( $res->{status} // '?' ) . ' ' . ( $res->{reason} // '' ) . "\n" if $opts{die_on_error};
            return undef;
        }
        my $data;
        try { $data = Xeno::Util::decode_json( $res->{content}, utf8 => ( $opts{utf8} // true ) ) } catch ($e) {
            die "Failed to decode JSON from '$url': $e\n" if $opts{die_on_error};
            return undef;
        };
        return $data;
    }
};
#
1;
