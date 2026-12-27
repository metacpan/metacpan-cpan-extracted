use v5.40;
use experimental qw[class builtin];
#
class Xeno::Store v0.0.3 {
    use Archive::Tar ();
    use Digest::SHA    qw[sha256_hex];
    use Fcntl          qw[:flock];
    use File::Find     qw[find];
    use File::Path     qw[remove_tree make_path];
    use File::Basename qw[dirname];
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Receipt;
    use Xeno::Util;
    use Xeno::Version;
    #
    field $root_dir : param : reader = undef;
    field $binary_caches : param = undef;
    #
    my sub _openbsd_store_dir ($preferred) {
        my ( $out, $rc ) = Xeno::Util::capture_cmd('mount');
        return $preferred unless $rc == 0 && defined $out && $out ne '';
        my ( %is_wx, @mounts );
        for my $line ( split /\r?\n/, $out ) {
            next unless $line =~ /\bon\s+(\S+)\s+type\s+\S+\s+\(([^)]*)\)/;
            my ( $mp, $opts ) = ( $1, $2 );
            $mp =~ s{/+\z}{} unless $mp eq '/';
            push @mounts, $mp;
            $is_wx{$mp} = true if $opts =~ /\bwxallowed\b/;
        }
        return $preferred unless %is_wx;
        my $check = $preferred;
        while ( !-e $check ) {
            my $parent = dirname($check);
            last if $parent eq $check;
            $check = $parent;
        }
        my ($pref_mp) = sort { length($b) <=> length($a) } grep { $check eq $_ || $_ eq '/' || index( $check, "$_/" ) == 0 } @mounts;
        return $preferred if defined $pref_mp && $is_wx{$pref_mp};
        my ($best)
            = sort { ( $b eq '/usr/local' ) <=> ( $a eq '/usr/local' ) || length($b) <=> length($a) }
            grep { $_ ne '/' && -d $_ && -w $_ } keys %is_wx;
        return defined $best ? File::Spec->catdir( $best, 'share', 'xeno', 'store' ) : $preferred;
    }
    my sub default_root_dir () {
        return File::Spec->catdir( $ENV{XENO_DATA_HOME}, 'store' ) if defined $ENV{XENO_DATA_HOME} && $ENV{XENO_DATA_HOME} ne '';
        if ( Xeno::Util::is_windows_os($^O) ) {
            my $base = $ENV{LOCALAPPDATA} // $ENV{USERPROFILE};
            return
                defined($base) &&
                $base ne '' ? File::Spec->catdir( $base, 'xeno', 'store' ) : File::Spec->catdir( File::Spec->tmpdir, 'xeno', 'store' );
        }
        my $xdg = $ENV{XDG_DATA_HOME};
        my $preferred
            = defined($xdg) &&
            $xdg ne '' ? File::Spec->catdir( $xdg, 'xeno', 'store' ) :
            ( defined( $ENV{HOME} ) &&
                $ENV{HOME} ne '' ? File::Spec->catdir( $ENV{HOME}, '.local', 'share', 'xeno', 'store' ) :
                File::Spec->catdir( File::Spec->tmpdir, 'xeno', 'store' ) );
        return _openbsd_store_dir($preferred) if $^O eq 'openbsd';
        return $preferred;
    }
    my sub sanitize_segment ( $val, $label ) {
        die "Store $label must be non-empty\n" unless defined $val && $val =~ /\S/;
        my $s = trim($val);
        die "Unsafe '..' in store $label '$val'\n" if $s =~ /(?:^|[\\\/])\.\.(?:[\\\/]|$)/ || $s eq '..';
        $s                                               =~ s{[\\/]+}{__}g;
        $s                                               =~ s{[:*?"<>|]}{_}g;
        return $s;
    }
    my sub dir_size ($dir) {
        return 0 unless -d $dir;
        my $bytes = 0;
        find(
            {   no_chdir => 1,
                wanted   => sub {
                    $bytes += -s $_ if -f $_ && !-l $_;
                }
            },
            $dir
        );
        return $bytes;
    }

    # Recursively replace concrete prefix paths with '${prefix}' (or vice versa)
    my sub rewrite_paths ( $val, $from_list, $to ) {
        return [ map { __SUB__->( $_, $from_list, $to ) } @$val ]                    if ref($val) eq 'ARRAY';
        return { map { $_ => __SUB__->( $val->{$_}, $from_list, $to ) } keys %$val } if ref($val) eq 'HASH';
        return $val unless defined $val && !ref($val);
        my $out    = $val;
        my $is_win = Xeno::Util::is_windows_os($^O);
        for my $from (@$from_list) {
            next unless defined $from && $from ne '';
            ( my $from_fwd = $from ) =~ s{\\}{/}g;
            if ($is_win) {
                $out =~ s/\Q$from\E(?=[\\\/:; \t"']|\z)/$to/gi;
                $out =~ s/\Q$from_fwd\E(?=[\\\/:; \t"']|\z)/$to/gi if $from_fwd ne $from;
            }
            else {
                $out =~ s/\Q$from\E(?=[\\\/:; \t"']|\z)/$to/g;
                $out =~ s/\Q$from_fwd\E(?=[\\\/:; \t"']|\z)/$to/g if $from_fwd ne $from;
            }
        }
        return $out;
    }
    ADJUST {
        $root_dir = File::Spec->canonpath( $root_dir // default_root_dir() );
        if ( !defined $binary_caches ) {
            my $raw = $ENV{XENO_BINARY_CACHE} // '';
            $binary_caches = [ grep { defined && $_ ne '' } map { trim($_) } split /[,;]/, $raw ];
        }
        else {
            $binary_caches = [ grep { defined && $_ ne '' } $binary_caches->@* ];
        }
    }
    method locks_dir ()     { File::Spec->catdir( $root_dir, '.locks' ) }
    method roots_dir ()     { File::Spec->catdir( $root_dir, '.roots' ) }
    method work_root ()     { File::Spec->catdir( $root_dir, '.work' ) }
    method binary_caches () { $binary_caches->@* }

    method short_digest ($digest) {
        return '' unless defined $digest && $digest ne '';
        return substr( $digest, 0, 8 );
    }
    method cache_dir () { Xeno::Util::default_cache_dir() }

    method cache_rel_path (%args) {
        my $name    = sanitize_segment( $args{name},    'name' );
        my $version = sanitize_segment( $args{version}, 'version' );
        my $abi_key = sanitize_segment( $args{abi_key}, 'abi_key' );
        my $digest  = sanitize_segment( $args{digest},  'digest' );
        my $short   = substr( $digest, 0, 8 );
        return "$name/$version/$abi_key-$short.tar.gz";
    }

    method push_cache ( $target, $cache_dest = undef ) {
        my $dest_root = $cache_dest // $binary_caches->[0] // die "No binary cache directory specified\n";
        die "push_cache() only supports local directory destinations (got '$dest_root')\n" if $dest_root =~ m{\A(?:https?|file)://}i;
        my $receipt = $self->_resolve_target($target) // die "Cannot push cache: '$target' not found in store\n";
        die "Cannot push cache: receipt for '$target' has no digest\n" unless defined $receipt->digest && $receipt->digest ne '';
        my $rel = $self->cache_rel_path(
            name    => $receipt->name,
            version => $receipt->version // '0.0.0',
            abi_key => $receipt->abi_key // 'noarch',
            digest  => $receipt->digest
        );
        my $dest_file = File::Spec->catfile( $dest_root, split m{/}, $rel );
        $self->export_slot( $receipt, $dest_file );
        require Xeno::Fetch;
        my $sha = Xeno::Fetch->new->sha256_file($dest_file);
        Xeno::Util::write_text( "$dest_file.sha256", "$sha\n" );
        return $dest_file;
    }

    method fetch_from_cache (%args) {
        my $digest = $args{digest} // return undef;
        my $caches = $args{caches} // $binary_caches;
        return undef unless ref($caches) eq 'ARRAY' && @$caches;
        my $rel = $self->cache_rel_path(
            name    => $args{name},
            version => $args{version} // '0.0.0',
            abi_key => $args{abi_key} // 'noarch',
            digest  => $digest
        );
        my $pin = exists $args{pin} ? $args{pin} : false;
        for my $cache (@$caches) {
            next unless defined $cache && $cache ne '';
            if ( $cache =~ m{\A(?:https?|file)://}i ) {
                ( my $base = $cache ) =~ s{/+\z}{};
                require Xeno::Fetch;
                my $fetch   = Xeno::Fetch->new( ( defined( $args{http_client} ) ? ( http_client => $args{http_client} ) : () ) );
                my $tmp_tgz = File::Spec->catfile( $self->work_root, "bcache-$$-" . time() . '-' . int( rand(1_000_000) ) . '.tar.gz' );
                Xeno::Util::ensure_parent_dir($tmp_tgz);
                my $ok = eval {
                    my $sha_res = eval { $fetch->get( "$base/$rel.sha256", soft_offline => true ) };
                    my $want_sha;
                    if ( ref($sha_res) eq 'HASH' &&
                        $sha_res->{success} &&
                        defined $sha_res->{content} &&
                        $sha_res->{content} =~ /\A\s*([0-9a-fA-F]{64})\b/ ) {
                        $want_sha = lc($1);
                    }
                    $fetch->download( "$base/$rel", $tmp_tgz, ( defined($want_sha) ? ( sha256 => $want_sha ) : () ) );
                    1;
                };
                if ($ok) {
                    my $imported = eval { $self->import_slot( $tmp_tgz, pin => $pin, expected_digest => $digest ) };
                    unlink $tmp_tgz  if -f $tmp_tgz;
                    return $imported if defined $imported;
                }
                unlink $tmp_tgz if -f $tmp_tgz;
            }
            else {
                my @cands = ( File::Spec->catfile( $cache, split m{/}, $rel ), File::Spec->catfile( $cache, "$digest.tar.gz" ) );
                for my $file (@cands) {
                    next unless -f $file;
                    if ( -f "$file.sha256" ) {
                        require Xeno::Fetch;
                        my $txt = Xeno::Util::read_text("$file.sha256");
                        if ( $txt =~ /\A\s*([0-9a-fA-F]{64})\b/ ) {
                            next unless eval { Xeno::Fetch->new->verify_sha256( $file, $1 ); 1 };
                        }
                    }
                    my $imported = eval { $self->import_slot( $file, pin => $pin, expected_digest => $digest ) };
                    return $imported if defined $imported;
                }
            }
        }
        return undef;
    }

    method ensure_layout () {
        Xeno::Util::ensure_dir($root_dir);
        Xeno::Util::ensure_dir( $self->locks_dir );
        Xeno::Util::ensure_dir( $self->roots_dir );
        Xeno::Util::ensure_dir( $self->work_root );
        return $self;
    }

    # Canonical SHA-256 over identity, ABI, resolved options, and dependency Merkle digests
    method compute_digest (%args) {
        my $name      = $args{name}    // die "compute_digest requires 'name'\n";
        my $version   = $args{version} // '';
        my $kind      = lc( $args{kind} // 'library' );
        my $xeno_hash = $args{xeno_hash} // '';
        my $abi       = $args{abi}       // $args{abi_key};
        my $abi_key   = $abi isa Xeno::ABI ? $abi->abi_key($kind) : defined $abi ? $abi : Xeno::ABI->host_abi->abi_key($kind);
        my $options   = $args{options} // {};
        die "compute_digest 'options' must be a HASH ref\n" unless ref($options) eq 'HASH';
        my $raw_deps = $args{dependencies} // [];
        die "compute_digest 'dependencies' must be an ARRAY ref\n" unless ref($raw_deps) eq 'ARRAY';
        my @dep_digests       = sort map { ref($_) eq 'HASH' ? ( $_->{digest} // $_->{id} // '' ) : ( $_ // '' ) } @$raw_deps;
        my $canonical_payload = {
            schema       => 1,
            name         => "$name",
            version      => "$version",
            kind         => $kind,
            xeno_hash    => "$xeno_hash",
            abi_key      => "$abi_key",
            options      => $options,
            dependencies => \@dep_digests
        };
        return sha256_hex( Xeno::Util::encode_json( $canonical_payload, utf8 => true, canonical => true, pretty => false ) );
    }

    method slot_dir (%args) {
        my $name    = sanitize_segment( $args{name},    'name' );
        my $version = sanitize_segment( $args{version}, 'version' );
        my $abi_key = sanitize_segment( $args{abi_key}, 'abi_key' );
        my $digest  = sanitize_segment( $args{digest},  'digest' );
        my $short   = substr( $digest, 0, 8 );
        return File::Spec->catdir( $root_dir, $name, $version, "$abi_key-$short" );
    }

    method receipt_path ($slot) {
        return File::Spec->catfile( $slot, '.xeno', 'receipt.json' );
    }

    method has_slot ($slot) {
        return defined($slot) && -d $slot && -f $self->receipt_path($slot);
    }

    method load_receipt ($slot) {
        my $rfile = $self->receipt_path($slot);
        die "No receipt found at '$rfile'\n" unless -f $rfile;
        my $raw_hash = Xeno::Util::read_json($rfile);
        if ( ref( $raw_hash->{metadata} ) eq 'HASH' && $raw_hash->{metadata}{external_prefix} ) {
            return Xeno::Receipt->from_hash($raw_hash);
        }
        my $expanded = rewrite_paths( $raw_hash, ['${prefix}'], $slot );
        $expanded->{prefix} = $slot;
        return Xeno::Receipt->from_hash($expanded);
    }

    method write_slot_receipt ( $target_dir, $receipt, @extra_prefixes ) {
        my $hash = $receipt->to_hash;
        return Xeno::Util::write_json( $self->receipt_path($target_dir), $hash, pretty => true )
            if ref( $hash->{metadata} ) eq 'HASH' && $hash->{metadata}{external_prefix};

        # Longest paths first so nested matches don't leave fragments
        my @from        = sort { length($b) <=> length($a) } grep { defined $_ && $_ ne '' } ( $target_dir, $receipt->prefix, @extra_prefixes );
        my $relocatable = rewrite_paths( $hash, \@from, '${prefix}' );
        $relocatable->{prefix} = '${prefix}';
        return Xeno::Util::write_json( $self->receipt_path($target_dir), $relocatable, pretty => true );
    }

    method lock_digest ( $digest, $code ) {
        die "lock_digest requires a CODE ref\n" unless ref($code) eq 'CODE';
        $self->ensure_layout;
        my $safe      = sanitize_segment( $digest, 'digest' );
        my $lock_file = File::Spec->catfile( $self->locks_dir, "$safe.lock" );
        open my $lfh, '>', $lock_file or die "Cannot open lockfile '$lock_file': $!\n";
        flock( $lfh, LOCK_EX ) or die "Cannot lock '$lock_file': $!\n";
        my $ok  = eval { $code->($lfh); 1 };
        my $err = $@;
        flock( $lfh, LOCK_UN );
        close $lfh;
        die $err unless $ok;
        return true;
    }

    method work_dir ($digest) {
        my $safe  = sanitize_segment( $digest, 'digest' );
        my $short = substr( $safe, 0, 12 );
        return File::Spec->catdir( $self->work_root, $short );
    }

    method prepare_work ($digest) {
        $self->ensure_layout;
        my $wroot = $self->work_dir($digest);
        remove_tree($wroot) if -d $wroot;
        my %dirs = (
            root  => $wroot,
            src   => File::Spec->catdir( $wroot, 'src' ),
            bld   => File::Spec->catdir( $wroot, 'bld' ),
            stage => File::Spec->catdir( $wroot, 'stage' )
        );
        Xeno::Util::ensure_dir( $dirs{$_} ) for qw[root src bld stage];
        return \%dirs;
    }
    my sub _rewrite_stage_paths ( $content, $stage_dir, $slot_dir ) {
        my $lead  = ( $stage_dir =~ m{\A([/\\])} ) ? '[\\\\/]' : '';
        my @parts = grep {length} split m{[/\\]+}, $stage_dir;
        return $content unless @parts;
        my $re  = $lead . join( '[\\\\/]', map { quotemeta($_) } @parts );
        my $fwd = $slot_dir;
        $fwd =~ s{\\}{/}g;
        my $seen = 0;
        $content =~ s{($re)}{ $seen = 1; index($1, '\\') >= 0 ? $slot_dir : $fwd }ge;
        return $seen ? $content : undef;
    }
    my sub _fixup_slot_paths ( $stage_dir, $slot_dir ) {
        for my $sub ( 'bin', 'Scripts', '' ) {
            my $d = $sub eq '' ? $stage_dir : File::Spec->catdir( $stage_dir, $sub );
            next unless -d $d;
            opendir my $dh, $d or next;
            my @files = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
            closedir $dh;
            for my $f (@files) {
                my $path = File::Spec->catfile( $d, $f );
                next unless -f $path;
                if ( Xeno::Util::is_windows_os($^O) && $f =~ /\.exe\z/i ) {
                    my $bytes = eval { Xeno::Util::read_bytes($path) } // next;
                    if ( $bytes =~ m{(#!(?:")?[^"\r\n]*?[\\/]python(?:\.exe)?(?:")?)([^\r\n]*)(\r?\n)} ) {
                        my $old_shebang = "$1$2$3";
                        my $orig_len    = length($old_shebang);
                        my $eol         = $3;
                        my $py_rel
                            = ( -f File::Spec->catfile( $d, 'python.exe' ) )       ? '<launcher_dir>\\python.exe' :
                            ( -f File::Spec->catfile( $stage_dir, 'python.exe' ) ) ? '<launcher_dir>\\..\\python.exe' :
                            undef;
                        if ( defined $py_rel ) {
                            my $target = '#!"' . $py_rel . '"' . $2;
                            if ( length($target) + length($eol) <= $orig_len ) {
                                my $pad_len     = $orig_len - length($target) - length($eol);
                                my $new_shebang = $target . ( ' ' x $pad_len ) . $eol;
                                my $pos         = index( $bytes, $old_shebang );
                                if ( $pos >= 0 ) {
                                    substr( $bytes, $pos, $orig_len, $new_shebang );
                                    eval { Xeno::Util::write_bytes( $path, $bytes ) };
                                }
                            }
                        }
                    }
                }
                else {
                    my $content = eval { Xeno::Util::read_bytes($path) } // next;
                    next if length($content) > 8 * 1024 * 1024 || index( $content, "\0" ) >= 0;
                    my $updated = _rewrite_stage_paths( $content, $stage_dir, $slot_dir );
                    eval { Xeno::Util::write_bytes( $path, $updated ) } if defined $updated;
                }
            }
        }
        my $lead  = ( $stage_dir =~ m{\A([/\\])} ) ? '[\\\\/]' : '';
        my @parts = grep {length} split m{[/\\]+}, $stage_dir;
        return unless @parts;
        my $stage_re = $lead . join( '[\\\\/]', map { quotemeta($_) } @parts );
        return unless length $stage_re;
        find(
            {   no_chdir => 1,
                wanted   => sub {
                    return unless -f $_ && !-l $_;
                    return if index( $_, File::Spec->catdir('.xeno') ) >= 0;
                    my $content = eval { Xeno::Util::read_bytes($_) } // return;
                    return if length($content) > 8 * 1024 * 1024 || index( $content, "\0" ) >= 0;
                    return unless $content =~ /$stage_re/;
                    my $updated = _rewrite_stage_paths( $content, $stage_dir, $slot_dir );
                    eval { Xeno::Util::write_bytes( $_, $updated ) } if defined $updated;
                }
            },
            $stage_dir
        );
    }

    method promote ( $stage_dir, $receipt, %opts ) {
        die "promote() requires a valid stage directory '$stage_dir'\n" unless defined $stage_dir && -d $stage_dir;
        die "promote() requires a Xeno::Receipt instance\n"             unless $receipt isa Xeno::Receipt;
        die "promote() receipt must have a digest\n"                    unless defined $receipt->digest && $receipt->digest ne '';
        my $slot = $self->slot_dir(
            name    => $receipt->name,
            version => $receipt->version // '0.0.0',
            abi_key => $receipt->abi_key // Xeno::ABI->host_abi->abi_key( $receipt->kind ),
            digest  => $receipt->digest
        );
        my $promoted;
        $self->lock_digest(
            $receipt->digest,
            sub {
                if ( !$opts{force} && $self->has_slot($slot) ) {
                    $promoted = $self->load_receipt($slot);
                    return;
                }
                remove_tree($slot) if -e $slot;
                Xeno::Util::ensure_parent_dir($slot);
                _fixup_slot_paths( $stage_dir, $slot );

                # Write relocatable receipt inside stage_dir before atomic move
                $self->write_slot_receipt( $stage_dir, $receipt, $slot );
                my $moved        = rename $stage_dir, $slot;
                my $used_copy_fb = false;
                if ( !$moved && Xeno::Util::is_windows_os($^O) ) {
                    require Time::HiRes;
                    for my $delay ( 0.05, 0.1, 0.2, 0.4, 0.8 ) {
                        Time::HiRes::sleep($delay);
                        $moved = rename $stage_dir, $slot;
                        last if $moved;
                    }
                    if ( !$moved ) {
                        my $ok = eval {
                            Xeno::Util::copy_tree( $stage_dir, $slot );
                            $self->write_slot_receipt( $slot, $receipt, $stage_dir );
                            1;
                        };
                        my $err = $@;
                        if ($ok) { $moved = 1; $used_copy_fb = true; }
                        else {
                            eval { remove_tree($slot) };
                            die $err;
                        }
                    }
                }
                die "Failed to promote '$stage_dir' to '$slot': $!\n" unless $moved;

                # Clean up leftover .work/<digest12>/{src,bld} if staged inside work_root
                my $wparent = dirname($stage_dir);
                my $wroot   = $self->work_root;
                my $in_work = Xeno::Util::is_windows_os($^O) ? ( lc( File::Spec->canonpath( dirname($wparent) ) ) eq lc($wroot) ) :
                    ( File::Spec->canonpath( dirname($wparent) ) eq $wroot );
                remove_tree( $wparent, ( $used_copy_fb ? { error => \my $rm_err } : () ) ) if $in_work && -d $wparent;
                $promoted = $self->load_receipt($slot);
            }
        );
        return $promoted;
    }

    method list_installed ( $filter_name = undef ) {
        return () unless -d $root_dir;
        my @found;
        opendir( my $dh_root, $root_dir ) or return ();
        my @pkgs = sort grep { !/\A\./ && -d File::Spec->catdir( $root_dir, $_ ) } readdir($dh_root);
        closedir($dh_root);
        for my $pkg_dir (@pkgs) {
            my $pkg_path = File::Spec->catdir( $root_dir, $pkg_dir );
            opendir( my $dh_ver, $pkg_path ) or next;
            my @vers = sort grep { !/\A\./ && -d File::Spec->catdir( $pkg_path, $_ ) } readdir($dh_ver);
            closedir($dh_ver);
            for my $ver_dir (@vers) {
                my $ver_path = File::Spec->catdir( $pkg_path, $ver_dir );
                opendir( my $dh_slot, $ver_path ) or next;
                my @slots = sort grep { !/\A\./ && -d File::Spec->catdir( $ver_path, $_ ) } readdir($dh_slot);
                closedir($dh_slot);
                for my $slot_name (@slots) {
                    my $slot = File::Spec->catdir( $ver_path, $slot_name );
                    next unless $self->has_slot($slot);
                    try {
                        my $r = $self->load_receipt($slot);
                        next if defined $filter_name && $r->name ne $filter_name;
                        push @found, { slot => $slot, receipt => $r };
                    }
                    catch ($e) {
                        next;
                    }
                }
            }
        }
        return @found;
    }

    method find_by_digest ($digest) {
        return undef unless defined $digest && $digest ne '';
        for my $entry ( $self->list_installed ) {
            return $entry->{receipt} if ( $entry->{receipt}->digest // '' ) eq $digest;
        }
        return undef;
    }

    # Root pinning (.roots/) & mark and sweep gc
    method pin_root ( $receipt, %meta ) {
        die "pin_root() requires a Xeno::Receipt with a digest\n"
            unless $receipt isa Xeno::Receipt && defined $receipt->digest && $receipt->digest ne '';
        $self->ensure_layout;
        my $safe = sanitize_segment( $receipt->digest, 'digest' );
        my $path = File::Spec->catfile( $self->roots_dir, "$safe.json" );
        Xeno::Util::write_json(
            $path,
            {   digest  => $receipt->digest,
                name    => $receipt->name,
                version => $receipt->version,
                abi_key => $receipt->abi_key,
                slot    => $receipt->prefix,
                spec    => $meta{spec}
            },
            pretty => true
        );
        return $path;
    }

    method list_roots () {
        my $rdir = $self->roots_dir;
        return () unless -d $rdir;
        opendir( my $dh, $rdir ) or return ();
        my @files = sort grep { /\.json\z/ && -f File::Spec->catfile( $rdir, $_ ) } readdir($dh);
        closedir $dh;
        my @roots;
        for my $f (@files) {
            my $data = eval { Xeno::Util::read_json( File::Spec->catfile( $rdir, $f ) ) };
            push @roots, $data if ref($data) eq 'HASH' && defined $data->{digest};
        }
        return @roots;
    }

    method unpin_root ($target) {
        die "unpin_root() requires a digest, package name, or Xeno::Receipt\n" unless defined $target && $target ne '';
        my $rdir = $self->roots_dir;
        return () unless -d $rdir;
        my $want_digest = $target isa Xeno::Receipt ? $target->digest : undef;
        my @removed;
        for my $rt ( $self->list_roots ) {
            my $match = defined($want_digest) ? ( $rt->{digest} eq $want_digest ) : ( $rt->{digest} eq $target || ( $rt->{name} // '' ) eq $target );
            next unless $match;
            my $safe = sanitize_segment( $rt->{digest}, 'digest' );
            my $path = File::Spec->catfile( $rdir, "$safe.json" );
            unlink $path if -f $path;
            push @removed, $rt;
        }
        return @removed;
    }

    method remove ( $target, %opts ) {
        my @unpinned = $self->unpin_root($target);
        my $gc_res   = $opts{gc} ? $self->gc( dry_run => $opts{dry_run} // false ) : undef;
        return { unpinned => \@unpinned, gc => $gc_res };
    }

    method gc (%opts) {
        my $dry_run       = $opts{dry_run}             // false;
        my $keep_latest   = $opts{keep_latest}         // false;
        my $ignore_stored = $opts{ignore_stored_roots} // false;
        my $extra_roots   = $opts{extra_roots}         // [];
        my @installed     = $self->list_installed;
        my %by_digest;
        for my $entry (@installed) {
            my $d = $entry->{receipt}->digest // next;
            $by_digest{$d} = $entry;
        }
        my @queue = ( ( $ignore_stored ? () : map { $_->{digest} } $self->list_roots ), @$extra_roots );
        if ($keep_latest) {
            my %latest_by_key;
            for my $entry (@installed) {
                my $r   = $entry->{receipt};
                my $key = ( $r->name // '' ) . "\0" . ( $r->abi_key // '' );
                my $cur = $latest_by_key{$key};
                if ( !$cur ) {
                    $latest_by_key{$key} = $r;
                }
                else {
                    my $cmp = eval { Xeno::Version::compare( $r->version // '0', $cur->version // '0' ) } // 0;
                    $latest_by_key{$key} = $r if $cmp > 0;
                }
            }
            push @queue, map { $_->digest } grep { defined $_->digest } values %latest_by_key;
        }

        # Mark phase: BFS over transitive dependencies
        my %alive;
        while ( my $dig = shift @queue ) {
            next unless defined $dig && $dig ne '';
            next if $alive{$dig}++;
            if ( my $entry = $by_digest{$dig} ) {
                for my $dep ( $entry->{receipt}->dependencies ) {
                    my $dep_dig = ref($dep) eq 'HASH' ? $dep->{digest} : $dep;
                    push @queue, $dep_dig if defined $dep_dig && !$alive{$dep_dig};
                }
            }
        }

        # Sweep phase
        my ( @kept, @removed, @work_removed );
        my $freed_bytes = 0;
        for my $entry (@installed) {
            my $r = $entry->{receipt};
            my $d = $r->digest // '';
            if ( $d ne '' && $alive{$d} ) {
                push @kept, { digest => $d, name => $r->name, version => $r->version, slot => $entry->{slot} };
                next;
            }
            my $sz = dir_size( $entry->{slot} );
            $freed_bytes += $sz;
            push @removed, { digest => $d, name => $r->name, version => $r->version, slot => $entry->{slot}, bytes => $sz };
            if ( !$dry_run ) {
                remove_tree( $entry->{slot} );

                # Prune empty <version> and <pkg> parent directories cleanly
                my $ver_dir = dirname( $entry->{slot} );
                rmdir $ver_dir if defined $ver_dir && $ver_dir ne $root_dir && -d $ver_dir;
                my $pkg_dir = dirname($ver_dir);
                rmdir $pkg_dir if defined $pkg_dir && $pkg_dir ne $root_dir && -d $pkg_dir;
            }
        }

        # Clean stale .work/* directories
        my $wroot = $self->work_root;
        if ( -d $wroot ) {
            opendir( my $dh, $wroot ) or ();
            if ($dh) {
                my @wdirs = sort grep { !/\A\./ && -d File::Spec->catdir( $wroot, $_ ) } readdir($dh);
                closedir($dh);
                for my $wd (@wdirs) {
                    my $wpath = File::Spec->catdir( $wroot, $wd );
                    my $sz    = dir_size($wpath);
                    $freed_bytes += $sz;
                    push @work_removed, { path => $wpath, bytes => $sz };
                    remove_tree($wpath) unless $dry_run;
                }
            }
        }
        return { dry_run => $dry_run, kept => \@kept, removed => \@removed, work_removed => \@work_removed, freed_bytes => $freed_bytes };
    }

    method prune_work (%opts) {
        my $wroot = $self->work_root;
        return { removed => [], freed_bytes => 0 } unless -d $wroot;
        my @removed;
        my $freed = 0;
        opendir( my $dh, $wroot ) or return { removed => [], freed_bytes => 0 };
        my @dirs = sort grep { !/\A\./ && -d File::Spec->catdir( $wroot, $_ ) } readdir($dh);
        closedir $dh;
        for my $d (@dirs) {
            my $path = File::Spec->catdir( $wroot, $d );
            my $sz   = dir_size($path);
            $freed += $sz;
            push @removed, { path => $path, bytes => $sz };
            remove_tree($path) unless $opts{dry_run};
        }
        return { removed => \@removed, freed_bytes => $freed, dry_run => $opts{dry_run} ? true : false };
    }

    method _resolve_target ($target) {
        return $target if $target isa Xeno::Receipt;
        my $receipt = $self->find_by_digest($target);
        return $receipt if defined $receipt;
        my @by_name = grep { $_->{receipt}->name eq $target } $self->list_installed;
        return $by_name[0]{receipt} if @by_name;
        return undef;
    }

    method export_slot ( $target, $dest_path ) {
        my $receipt  = $self->_resolve_target($target) // die "Cannot export: slot '$target' not found in store\n";
        my $slot_dir = $receipt->prefix;
        die "Cannot export: slot directory '$slot_dir' does not exist\n" unless defined $slot_dir && -d $slot_dir;
        my $canon_dest = File::Spec->canonpath($dest_path);
        my $parent     = dirname($canon_dest);
        make_path($parent) unless -d $parent;
        if ( $canon_dest =~ /\.(?:tar\.gz|tgz)\z/i ) {
            my $tar   = Archive::Tar->new;
            my @stack = ( [ '', $slot_dir ] );
            while ( my $pair = shift @stack ) {
                my ( $rel_base, $abs_dir ) = @$pair;
                opendir my $dh, $abs_dir or die "Cannot read '$abs_dir': $!\n";
                my @entries = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
                closedir $dh;
                for my $e (@entries) {
                    my $abs_p = File::Spec->catfile( $abs_dir, $e );
                    my $rel_p = ( $rel_base eq '' ) ? $e : "$rel_base/$e";
                    $rel_p =~ s{\\}{/}g;
                    if ( -l $abs_p && !Xeno::Util::is_windows_os($^O) ) {
                        my $link_target = readlink $abs_p;
                        $tar->add_data( $rel_p, '', { type => Archive::Tar::SYMLINK, linkname => $link_target } );
                    }
                    elsif ( -d $abs_p ) {
                        push @stack, [ $rel_p, $abs_p ];
                    }
                    elsif ( -f $abs_p ) {
                        my $content = Xeno::Util::read_bytes($abs_p);
                        my $mode    = ( stat($abs_p) )[2] & 0777;
                        $tar->add_data( $rel_p, $content, { mode => $mode } );
                    }
                }
            }
            $tar->write( $canon_dest, Archive::Tar::COMPRESS_GZIP ) or
                die "Failed to write export tarball '$canon_dest': " . ( $tar->error // 'unknown error' ) . "\n";
        }
        else {
            Xeno::Util::copy_tree( $slot_dir, $canon_dest );
        }
        return $canon_dest;
    }

    method import_slot ( $src_path, %opts ) {
        die "Import source must be specified\n" unless defined $src_path && $src_path =~ /\S/;
        my $canon_src = File::Spec->canonpath($src_path);
        die "Import source '$canon_src' does not exist\n" unless -e $canon_src;
        my $pin   = exists $opts{pin} ? $opts{pin} : true;
        my $force = $opts{force} // false;
        $self->ensure_layout;
        my $stage_dir = File::Spec->catdir( $self->work_root, "import-$$-" . time() . '-' . int( rand(1_000_000) ) );
        Xeno::Util::ensure_dir($stage_dir);
        try {
            if ( -d $canon_src ) {
                Xeno::Util::copy_tree( $canon_src, $stage_dir );
            }
            else {
                require Xeno::Fetch;
                my $fetch = Xeno::Fetch->new;
                my $fmt;
                if    ( $canon_src =~ /\.(?:tar\.gz|tgz)\z/i )    { $fmt = 'tar.gz' }
                elsif ( $canon_src =~ /\.(?:tar\.xz|txz)\z/i )    { $fmt = 'tar.xz' }
                elsif ( $canon_src =~ /\.(?:tar\.bz2|tbz2?)\z/i ) { $fmt = 'tar.bz2' }
                elsif ( $canon_src =~ /\.zip\z/i )                { $fmt = 'zip' }
                elsif ( $canon_src =~ /\.tar\z/i )                { $fmt = 'tar' }
                else  { die "Unsupported import format for '$canon_src' (expected .tar.gz, .tgz, .zip, or directory)\n" }
                $fetch->extract( $canon_src, $stage_dir, format => $fmt );
            }
            my $rfile = $self->receipt_path($stage_dir);
            die "Import bundle '$canon_src' does not contain .xeno/receipt.json\n" unless -f $rfile;
            my $raw     = Xeno::Util::read_json($rfile);
            my $name    = $raw->{name}    // die "Imported receipt is missing 'name'\n";
            my $version = $raw->{version} // die "Imported receipt is missing 'version'\n";
            my $kind    = $raw->{kind}    // 'library';
            my $abi_key = $raw->{abi_key} // die "Imported receipt is missing 'abi_key'\n";
            my $digest  = $raw->{digest}  // die "Imported receipt is missing 'digest'\n";

            if ( defined( $opts{expected_digest} ) && lc($digest) ne lc( $opts{expected_digest} ) ) {
                die "Imported bundle digest mismatch: expected '$opts{expected_digest}', got '$digest'\n";
            }
            my $final_slot = $self->slot_dir( name => $name, version => $version, abi_key => $abi_key, digest => $digest );
            if ( -d $final_slot && !$force ) {
                remove_tree($stage_dir);
                my $existing = $self->load_receipt($final_slot);
                $self->pin_root($existing) if $pin;
                return $existing;
            }
            my $expanded = rewrite_paths( $raw, ['${prefix}'], $final_slot );
            $expanded->{prefix} = $final_slot;
            my $receipt = Xeno::Receipt->from_hash($expanded);
            $self->write_slot_receipt( $stage_dir, $receipt );
            Xeno::Util::ensure_parent_dir($final_slot);
            remove_tree($final_slot) if -d $final_slot;
            rename $stage_dir, $final_slot or die "Failed to commit imported slot to '$final_slot': $!\n";
            my $loaded = $self->load_receipt($final_slot);
            $self->pin_root($loaded) if $pin;
            return $loaded;
        }
        catch ($err) {
            remove_tree($stage_dir) if -d $stage_dir;
            die $err;
        }
    }

    method register_external ($receipt) {
        die "register_external() requires a Xeno::Receipt instance\n" unless $receipt isa Xeno::Receipt;
        my $ver    = $receipt->version  // '0.0.0';
        my $ak     = $receipt->abi_key  // Xeno::ABI->host_abi->abi_key( $receipt->kind );
        my $prov   = $receipt->provider // 'external';
        my $digest = $receipt->digest   // $self->compute_digest(
            name         => $receipt->name,
            version      => $ver,
            kind         => $receipt->kind,
            xeno_hash    => "provider:$prov:" . ( $receipt->prefix // '' ),
            abi          => $ak,
            options      => $receipt->options,
            dependencies => [ $receipt->dependencies ]
        );
        my %h = $receipt->to_hash->%*;
        $h{version}                   = $ver;
        $h{abi_key}                   = $ak;
        $h{digest}                    = $digest;
        $h{metadata}{external_prefix} = true;
        my $reg  = Xeno::Receipt->from_hash( \%h );
        my $slot = $self->slot_dir( name => $reg->name, version => $ver, abi_key => $ak, digest => $digest );
        $self->lock_digest(
            $digest,
            sub {
                Xeno::Util::ensure_dir($slot);
                $self->write_slot_receipt( $slot, $reg );
            }
        );
        return $self->load_receipt($slot);
    }

    method clean_cache (%opts) {
        my $cache = $self->cache_dir;
        my ( $freed, @removed ) = ( 0, () );
        for my $sub (qw[downloads raw repos]) {
            my $d = File::Spec->catdir( $cache, $sub );
            next unless -d $d;
            $freed += dir_size($d);
            push @removed, $d;
            remove_tree($d) unless $opts{dry_run};
        }
        return { freed_bytes => $freed, removed => \@removed, cache_dir => $cache, dry_run => $opts{dry_run} ? true : false };
    }

    method scan_packages (@patterns) {
        my @all = $self->list_installed;
        my @filtered;
        if (@patterns) {
            for my $p (@patterns) {
                next unless defined $p && $p =~ /\S/;
                my $re = ( $p =~ /[*?]/ ) ? do { ( my $q = $p ) =~ s/\*/.*/g; $q =~ s/\?/./g; qr/\A$q\z/i } : qr/\A\Q$p\E\z/i;
                push @filtered, grep { ( $_->{receipt}->name // '' ) =~ $re } @all;
            }
        }
        else {
            @filtered = @all;
        }
        my %seen;
        my @unique = grep { !$seen{ $_->{slot} }++ } @filtered;
        my @results;
        for my $entry (@unique) {
            my $r    = $entry->{receipt};
            my $slot = $entry->{slot};
            my $pfx  = $r->prefix;
            my @missing;
            push @missing, 'prefix'       unless defined($pfx) && -d $pfx;
            push @missing, 'receipt.json' unless -f $self->receipt_path($slot);
            for my $b  ( $r->bin_dirs )          { push @missing, "bin_dir: $b"        unless -d $b }
            for my $i  ( $r->include_dirs )      { push @missing, "include_dir: $i"    unless -d $i }
            for my $l  ( $r->lib_dirs )          { push @missing, "lib_dir: $l"        unless -d $l }
            for my $pc ( $r->pkgconfig_dirs )    { push @missing, "pkgconfig_dir: $pc" unless -d $pc }
            for my $cm ( $r->cmake_prefix_dirs ) { push @missing, "cmake_dir: $cm"     unless -d $cm }
            push @results, { receipt => $r, status => @missing ? 'broken' : 'ok', missing => \@missing };
        }
        return @results;
    }
};
#
1;
