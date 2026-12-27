use v5.40;
use experimental qw[builtin];

package Xeno::Util v0.0.3 {
    use Encode         qw[encode FB_CROAK];
    use Exporter       qw[import];
    use File::Basename qw[basename dirname];
    use File::Path     qw[make_path remove_tree];
    use File::Copy     qw[copy];
    use File::Find     qw[find];
    use JSON::PP       ();
    our %EXPORT_TAGS = (
        environment => [
            qw[is_windows_os detect_jobs find_in_env_path quote_flag default_cache_dir capture_cmd is_subhost git_windows_on_cygwin git_path_for_cmd git_url_for_cmd win_short_path]
        ],
        file => [
            qw[find_bin copy copy_file copy_tree ensure_dir ensure_parent_dir find merge_move_tree remove_tree read_bytes write_bytes read_text write_text]
        ],
        json     => [qw[json_codec encode_json decode_json read_json write_json]],
        list     => [qw[dedup_first dedup_last]],
        equality => [qw[values_equal]]
    );
    {
        my %seen;
        push @{ $EXPORT_TAGS{all} }, grep { !$seen{$_}++ } @{ $EXPORT_TAGS{$_} } for keys %EXPORT_TAGS;
    }
    #
    our @EXPORT_OK = sort @{ $EXPORT_TAGS{all} };
    #
    my $TMP_SEQ = 0;

    sub values_equal ( $a, $b ) {
        return true                 if !defined($a) && !defined($b);
        return false                if !defined($a)         || !defined($b);
        return ( !!$a ) == ( !!$b ) if builtin::is_bool($a) || builtin::is_bool($b);
        return "$a" eq "$b";
    }

    sub is_windows_os ( $os = $^O ) {
        return false unless defined $os;
        return lc($os) =~ /\A(?:mswin32|windows|win32|win64)\z/;
    }

    sub detect_jobs () {
        return int( $ENV{XENO_JOBS} ) if defined $ENV{XENO_JOBS} && $ENV{XENO_JOBS} =~ /\A\d+\z/ && $ENV{XENO_JOBS} >= 1;
        return int( $ENV{NUMBER_OF_PROCESSORS} ) if defined $ENV{NUMBER_OF_PROCESSORS} && $ENV{NUMBER_OF_PROCESSORS} =~ /\A\d+\z/;
        if ( !Xeno::Util::is_windows_os($^O) ) {
            my $n = qx(nproc 2>/dev/null) || qx(sysctl -n hw.ncpu 2>/dev/null) || '';
            return int($1) if $n =~ /(\d+)/ && $1 >= 1;
        }
        return 4;
    }

    sub find_in_env_path ( $bin, $env_hash = \%ENV, $abi_or_os = $^O ) {
        my $is_win = ( ref($abi_or_os) && builtin::blessed($abi_or_os) && $abi_or_os->can('is_windows') ) ? $abi_or_os->is_windows :
            is_windows_os($abi_or_os);
        my $sep  = $is_win ? ';' : ':';
        my @exts = ('');
        if ( $is_win && $bin !~ /\.[A-Za-z0-9]+\z/ ) {
            my $pe = ( ref($env_hash) eq 'HASH' ? $env_hash->{PATHEXT} : undef ) // $ENV{PATHEXT} // '.COM;.EXE;.BAT;.CMD';
            @exts = ( '', map { lc($_) } split /;/, $pe );
        }
        my $path_str = ref($env_hash) eq 'HASH' ? ( $env_hash->{PATH} // '' ) : '';
        for my $dir ( split /\Q$sep\E/, $path_str ) {
            next unless defined $dir && $dir ne '';
            for my $ext (@exts) {
                my $p = File::Spec->catfile( $dir, "$bin$ext" );
                return $p if -f $p && !-d $p && ( -x $p || ( $is_win && $ext ne '' ) );
            }
        }
        return undef;
    }

    sub find_bin ( $bin, $target_os = $^O ) {
        my $is_win = is_windows_os($target_os);
        my $sep    = $is_win ? ';' : ':';
        my @exts   = ('');
        if ( $is_win && $bin !~ /\.[A-Za-z0-9]+\z/ ) {
            my $pathext = $ENV{PATHEXT} // '.COM;.EXE;.BAT;.CMD';
            @exts = ( '', split /;/, $pathext );
        }
        for my $dir ( split /\Q$sep\E/, ( $ENV{PATH} // '' ) ) {
            next unless defined $dir && $dir ne '';
            for my $ext (@exts) {
                my $p = File::Spec->catfile( $dir, "$bin$ext" );
                return $p if -f $p && !-d $p && ( -x $p || ( $is_win && $ext ne '' ) );
            }
        }
        return undef;
    }

    sub dedup_first (@items) {
        my %seen;
        return grep { defined $_ && $_ ne '' && !$seen{$_}++ } @items;
    }

    sub dedup_last (@items) {
        my %seen;
        return reverse grep { defined $_ && $_ ne '' && !$seen{$_}++ } reverse @items;
    }

    sub quote_flag ($flag) {
        return '' unless defined $flag;
        return $flag unless $flag =~ /[\s"]/;
        my $escaped = $flag =~ s/"/\\"/gr;
        return qq{"$escaped"};
    }

    sub copy_file ( $src, $dst ) {
        return copy( $src, $dst );
    }

    sub copy_tree ( $src, $dst ) {
        return unless defined $src && -d $src;
        ensure_dir($dst);
        opendir( my $dh, $src ) or die "Cannot opendir '$src': $!\n";
        my @entries = grep { $_ ne '.' && $_ ne '..' } readdir($dh);
        closedir($dh);
        for my $e (@entries) {
            my $sp = File::Spec->catfile( $src, $e );
            my $dp = File::Spec->catfile( $dst, $e );
            if ( -l $sp && !is_windows_os($^O) ) {
                my $target = readlink($sp);
                unlink $dp if -l $dp || -e $dp;
                symlink $target, $dp or die "Cannot symlink '$dp': $!\n";
            }
            elsif ( -d $sp ) {
                __SUB__->( $sp, $dp );
            }
            elsif ( -f $sp ) {
                copy( $sp, $dp ) or die "Cannot copy '$sp' to '$dp': $!\n";
                my $mode = ( stat($sp) )[2];
                if ( defined $mode && !is_windows_os($^O) ) {
                    chmod( $mode & 0777, $dp ) == 1 or die "Cannot chmod '$dp': $!\n";
                }
            }
        }
    }

    sub merge_move_tree ( $src, $dst ) {
        return unless -d $src;
        ensure_dir($dst);
        opendir( my $dh, $src ) or return;
        my @entries = grep { $_ ne '.' && $_ ne '..' } readdir($dh);
        closedir($dh);
        for my $e (@entries) {
            my $sp = File::Spec->catfile( $src, $e );
            my $dp = File::Spec->catfile( $dst, $e );
            if ( -d $sp && !-l $sp && -d $dp ) {
                __SUB__->( $sp, $dp );
                rmdir $sp;
            }
            else {
                rename $sp, $dp or do {
                    if ( -l $sp && !is_windows_os($^O) ) {
                        my $target = readlink($sp);
                        unlink $dp if -l $dp || -e $dp;
                        symlink $target, $dp and unlink $sp;
                    }
                    elsif ( -d $sp ) {
                        copy_tree( $sp, $dp );
                        remove_tree($sp);
                    }
                    elsif ( -f $sp ) {
                        copy( $sp, $dp ) and unlink $sp;
                    }
                };
            }
        }
    }

    sub ensure_dir ($dir) {
        die "Directory path must be non-empty\n" unless defined $dir && $dir =~ /\S/;
        die "Path '$dir' exists and is not a directory\n" if -e $dir && !-d $dir;
        make_path($dir)                           unless -d $dir;
        die "Failed to create directory '$dir'\n" unless -d $dir;
        return $dir;
    }

    sub ensure_parent_dir ($path) {
        die "File path must be non-empty\n" unless defined $path && $path =~ /\S/;
        my $dir = dirname($path);
        ensure_dir($dir) if defined $dir && $dir ne '' && $dir ne '.';
        return $dir;
    }

    sub read_bytes ($path) {
        die "File path must be non-empty\n" unless defined $path && $path =~ /\S/;
        open my $fh, '<:raw', $path or die "Failed to open '$path' for reading: $!\n";
        local $/;
        my $bytes = <$fh> // '';
        close $fh or die "Failed to close '$path': $!\n";
        return $bytes;
    }

    sub write_bytes ( $path, $bytes ) {
        ensure_parent_dir($path);
        my $mode = -e $path ? ( stat($path) )[2] & 07777 : undef;
        remove_tree($path) if -d $path;
        my $tmp = "$path.tmp.$$." . ( ++$TMP_SEQ );
        eval {
            open my $fh, '>:raw', $tmp or die "Failed to open '$tmp' for writing: $!\n";
            print {$fh} ( $bytes // '' ) or die "Failed to write '$tmp': $!\n";
            close $fh                    or die "Failed to close '$tmp': $!\n";
            chmod( $mode, $tmp ) if defined $mode && !is_windows_os($^O);
            rename $tmp, $path or die "Failed to move '$tmp' to '$path': $!\n";
            1;
        } or
            do {
            my $err = $@ || "Failed to write '$path'\n";
            unlink $tmp if -e $tmp;
            die $err;
            };
        return $path;
    }

    sub read_text ($path) {
        die "File path must be non-empty\n" unless defined $path && $path =~ /\S/;
        open my $fh, '<:encoding(UTF-8)', $path or die "Failed to open '$path' for reading: $!\n";
        local $/;
        my $text = <$fh> // '';
        close $fh or die "Failed to close '$path': $!\n";
        return $text;
    }

    sub write_text ( $path, $text ) {
        my $bytes = encode( 'UTF-8', ( $text // '' ), FB_CROAK );
        return write_bytes( $path, $bytes );
    }

    sub json_codec (%opts) {
        my $pretty    = ( $opts{pretty}    // false ) ? 1 : 0;
        my $utf8      = ( $opts{utf8}      // true )  ? 1 : 0;
        my $canonical = ( $opts{canonical} // true )  ? 1 : 0;
        my $key       = "$utf8:$canonical:$pretty";
        state %cache;
        return $cache{$key} if defined $cache{$key};
        my $codec = JSON::PP->new->utf8($utf8)->canonical($canonical)->core_bools(1);
        $codec->pretty(1)->indent_length(2) if $pretty;
        return $cache{$key} = $codec;
    }

    sub encode_json ( $data, %opts ) {
        return json_codec(%opts)->encode($data);
    }

    sub decode_json ( $json, %opts ) {
        die "JSON input must be a non-empty string\n" unless defined $json && $json =~ /\S/;
        return json_codec(%opts)->decode($json);
    }

    sub read_json ( $path, %opts ) {
        return decode_json( read_bytes($path), %opts, utf8 => true );
    }

    sub write_json ( $path, $data, %opts ) {
        my $pretty = exists $opts{pretty} ? $opts{pretty} : true;
        return write_bytes( $path, encode_json( $data, %opts, utf8 => true, pretty => $pretty ) );
    }

    sub default_cache_dir () {
        return File::Spec->canonpath( $ENV{XENO_CACHE} ) if defined $ENV{XENO_CACHE} && $ENV{XENO_CACHE} ne '';
        if ( is_windows_os($^O) ) {
            my $base = $ENV{LOCALAPPDATA} // $ENV{USERPROFILE};
            return
                defined($base) &&
                $base ne '' ? File::Spec->catdir( $base, 'xeno', 'cache' ) : File::Spec->catdir( File::Spec->tmpdir, 'xeno', 'cache' );
        }
        my $xdg = $ENV{XDG_CACHE_HOME};
        return File::Spec->catdir( $xdg, 'xeno' ) if defined $xdg && $xdg ne '';
        return
            defined( $ENV{HOME} ) &&
            $ENV{HOME} ne '' ? File::Spec->catdir( $ENV{HOME}, '.cache', 'xeno' ) : File::Spec->catdir( File::Spec->tmpdir, 'xeno', 'cache' );
    }

    sub capture_cmd (@cmd) {
        open my $old_err, '>&', \*STDERR;
        open STDERR,      '>',  File::Spec->devnull;
        my $ok = open my $fh, '-|', @cmd;
        open STDERR, '>&', $old_err if $old_err;
        close $old_err if $old_err;
        return ( '', -1 ) unless $ok;
        local $/;
        my $out = <$fh> // '';
        close $fh;
        return ( $out, $? >> 8 );
    }

    sub git_windows_on_cygwin ( $git_bin = undef, $os = $^O ) {
        return false unless ( $os // '' ) eq 'cygwin';
        $git_bin //= find_bin( 'git', $os );
        return false unless defined $git_bin && $git_bin ne '';
        my ( $ep, $rc ) = capture_cmd( $git_bin, '--exec-path' );
        return true if $rc == 0 && defined($ep) && $ep =~ /\A[A-Za-z]:/;

        # Some Windows Git builds report a non-drive exec-path but still require
        # Windows-native paths (not Cygwin /tmp/...) for -C/URLs.
        my ( $ver, $vrc ) = capture_cmd( $git_bin, '--version' );
        return true if $vrc == 0 && defined($ver) && $ver =~ /\bwindows\b/i;
        return false;
    }

    sub git_path_for_cmd ( $path, $win_git_on_cygwin = false ) {
        return $path unless $win_git_on_cygwin && defined $path && $^O eq 'cygwin';
        return Cygwin::posix_to_win_path($path);
    }

    sub git_url_for_cmd ( $url, $win_git_on_cygwin = false ) {
        my $clean = $url;
        return $clean unless defined $clean;

        # Convert local dirs to file:// URIs so git honors --depth locally.
        if ( $clean !~ m{://} && -d $clean ) {
            my $abs = File::Spec->rel2abs($clean);
            if ($win_git_on_cygwin) {
                $clean = git_path_for_cmd( $abs, true );
                $clean =~ s{\\}{/}g;
            }
            else {
                ( my $p = $abs ) =~ s{\\}{/}g;
                $clean = $p =~ m{\A/} ? "file://$p" : "file:///$p";
            }
            return $clean;
        }
        if ( $win_git_on_cygwin && $clean =~ m{\Afile://(/.*)}i ) {
            my $raw = $1;
            if ( $raw =~ m{\A/([A-Za-z]:.*)} ) {
                $clean = $1;
            }
            else {
                $clean = git_path_for_cmd( $raw, true );
                $clean =~ s{\\}{/}g;
            }
        }
        return $clean;
    }

    sub win_short_path ($path) {
        return $path unless defined $path && $path ne '' && is_windows_os($^O) && $path =~ /\s/;
        my $cand = $path;
        eval {
            require Win32;
            my $short = Win32::GetShortPathName($cand);
            $cand = $short if defined $short && $short ne '' && $short !~ /\s/;
        };
        return $cand unless $cand =~ /\s/;
        my $is_file = -f $path;
        my $target  = -d $path ? $path : dirname($path);
        return $path unless defined $target && -d $target;
        my $parent = File::Spec->tmpdir;
        if ( $parent =~ /\s/ ) {
            my $cache = default_cache_dir();
            $parent = $cache unless $cache =~ /\s/;
        }
        return $path if $parent =~ /\s/;
        ensure_dir($parent);
        require Digest::SHA;
        my $junc = File::Spec->catdir( $parent, 'xeno-junc-' . substr( Digest::SHA::sha256_hex($target), 0, 8 ) );
        if ( !-d $junc ) {
            ( my $wl = $junc )   =~ s{/}{\\}g;
            ( my $wt = $target ) =~ s{/}{\\}g;
            system("cmd /c mklink /J \"$wl\" \"$wt\" >NUL 2>&1");
        }
        return $path unless -d $junc;
        return $is_file ? File::Spec->catfile( $junc, basename($path) ) : $junc;
    }

    sub is_subhost ( $host_abi, @hosts ) {
        my $hos = ( ref($host_abi) && $host_abi->can('os') ) ? $host_abi->os : lc( $host_abi // $^O );
        for my $raw (@hosts) {
            my $h = lc($raw);
            return true if $h eq 'msys'   && $^O eq 'MSWin32' && ( ( $ENV{MSYSTEM} // '' ) ne '' );
            return true if $h eq 'cygwin' && $^O eq 'cygwin';
            return true if $h eq $hos;
            return true if ( $h eq 'macosx' || $h eq 'macos' ) && ( $hos eq 'macosx' || $hos eq 'darwin' );
            return true if ref($host_abi) && $host_abi->can('is_plat') && $host_abi->is_plat($h);
        }
        return false;
    }
};
1
