package AmberDB::Base::Connect;

use 5.016;
use warnings;
use Carp qw(croak cluck);
use Digest::SHA qw(sha256_hex hmac_sha256);
use AmberDB::Base::OS;

our $VERSION      = '5.26.7';
my $CREATED       = '2026-12-05';
our $PBKDF2_ITERS = 100_000;
my $_rtlgenrand;

# ============================================================================
# CSPRNG & CONSTANT-TIME HELPERS
# ============================================================================

sub _random_bytes {
    my ($len) = @_;

    # 1. Native Windows (MSWin32): RtlGenRandom via Win32::API
    if ( AmberDB::Base::OS::os_is_win32() ) {
        unless ($_rtlgenrand) {
            if ( eval { require Win32::API; 1 } ) {
                $_rtlgenrand = Win32::API->new( 'advapi32', 'SystemFunction036', 'PN', 'I' );
            }
        }
        if ($_rtlgenrand) {
            my $buf = "\0" x $len;
            return $buf if $_rtlgenrand->Call( $buf, $len ) && length($buf) == $len;
        }
    }

    # 2. Linux, WSL, macOS, BSD, MSYS2/Cygwin: /dev/urandom device
    for my $dev ( '/dev/urandom', '/dev/arandom' ) {
        if ( -r $dev && sysopen( my $fh, $dev, 0 ) ) {
            binmode $fh;
            my $buf = '';
            while ( length($buf) < $len ) {
                my $n = sysread( $fh, $buf, $len - length($buf), length($buf) );
                last unless defined $n && $n > 0;
            }
            close $fh;
            return $buf if length($buf) == $len;
        }
    }

    croak "[AMBERDB_AUTH_ERROR] No cryptographically secure random source (CSPRNG) available";
}

sub _random_int {
    my ($max) = @_;
    return 0 if !$max || $max <= 1;

    my $limit = 4294967296 - ( 4294967296 % $max );
    my $val;
    do {
        $val = unpack( 'N', _random_bytes(4) );
    } while ( $val >= $limit );

    return $val % $max;
}

sub _ct_eq {
    my ( $a, $b ) = @_;
    return 0 unless defined $a && defined $b;
    my $len_a = length($a);
    my $len_b = length($b);
    my $diff  = $len_a ^ $len_b;
    my $min   = $len_a < $len_b ? $len_a : $len_b;
    for my $i ( 0 .. $min - 1 ) {
        $diff |= ord( substr( $a, $i, 1 ) ) ^ ord( substr( $b, $i, 1 ) );
    }
    return $diff == 0 ? 1 : 0;
}

sub _pbkdf2_sha256 {
    my ( $password, $salt, $iters ) = @_;
    my $u  = hmac_sha256( $salt . pack( 'N', 1 ), $password );
    my $dk = $u;
    for ( 2 .. $iters ) {
        $u = hmac_sha256( $u, $password );
        $dk ^= $u;
    }
    return unpack( 'H*', $dk );
}

# ============================================================================
# PASSWORD HASHING & VERIFICATION
# ============================================================================

# my $shadow = $adb->hash_password($password, [$salt], [$iters]);
# ---------------------------------------------------------------------
sub hash_password {
    my ( $self, $password, $salt, $iters ) = @_;
    return '' unless defined $password && length $password;

    # 32-character (128-bit) cryptographically secure hex salt
    $salt //= unpack( 'H*', _random_bytes(16) );
    $salt =~ tr/$//d;
    $iters ||= $PBKDF2_ITERS;

    my $hash = _pbkdf2_sha256( $password, $salt, $iters );
    return "pbkdf2_sha256\$$iters\$$salt\$$hash";
}

# my $ok = $adb->verify_password($password, $stored_shadow);
# ---------------------------------------------------------------------
sub verify_password {
    my ( $self, $password, $stored_shadow ) = @_;
    # Passwordless allowed if stored shadow is empty or undef
    return 1 if !defined $stored_shadow || !length $stored_shadow;
    $password //= '';

    my @parts = split /\$/, $stored_shadow, -1;
    my $algo  = $parts[0] // '';

    if ( $algo eq 'pbkdf2_sha256' && @parts == 4 ) {
        my ( undef, $iters, $salt, $expected ) = @parts;
        return 0 unless defined $iters && $iters =~ /\A\d+\z/ && $iters > 0 && defined $salt && defined $expected;
        my $computed = _pbkdf2_sha256( $password, $salt, $iters );
        return _ct_eq( lc($computed), lc($expected) );
    }

    if ( $algo eq 'sha256' && @parts == 3 ) {
        my ( undef, $salt, $expected ) = @parts;
        return 0 unless defined $salt && defined $expected;
        my $computed = sha256_hex( $salt . $password );
        return _ct_eq( lc($computed), lc($expected) );
    }

    return 0;
}

# ============================================================================
# DATABASE CONNECTION & CLIENT AUTH PROFILE (connect.pl)
# ============================================================================

sub _connect_file {
    my ($self) = @_;
    my $config_dir = $self->path('config_dir') || ( ( $self->path('dbase_dir') || "." ) . "/config" );
    return "$config_dir/connect.pl";
}

sub _load_connect_config {
    my ($self) = @_;
    my $file = $self->_connect_file();
    return undef unless -f $file;

    open my $fh, '<', $file or return undef;
    local $/;
    my $raw = <$fh>;
    close $fh;
    return undef unless defined $raw && $raw =~ /^\s*\{/;

    require JSON::PP;
    my $data = eval { JSON::PP::decode_json($raw) };
    return undef unless ref($data) eq 'HASH';

    # Auto-upgrade: if any user entry or top-level entry has plain 'password', hash into 'shadow' and delete 'password'
    my $modified = 0;
    if ( defined $data->{password} && length $data->{password} ) {
        $data->{shadow} = $self->hash_password( delete $data->{password} );
        $modified = 1;
    }
    if ( $data->{users} && ref( $data->{users} ) eq 'HASH' ) {
        for my $u ( keys %{ $data->{users} } ) {
            my $u_info = $data->{users}->{$u};
            next unless ref($u_info) eq 'HASH';
            if ( defined $u_info->{password} && length $u_info->{password} ) {
                $u_info->{shadow} = $self->hash_password( delete $u_info->{password} );
                $modified = 1;
            }
        }
    }
    if ($modified) {
        $self->_save_connect_config($data);
    }

    return $data;
}

sub _save_connect_config {
    my ( $self, $data ) = @_;
    my $file = $self->_connect_file();
    return unless defined $file && ref($data) eq 'HASH';

    my ($dir) = $file =~ m{^(.+)[/\\][^/\\]+$};
    $self->make_path($dir) if $dir && !$self->dir_exist($dir);

    require JSON::PP;
    my $json = JSON::PP->new->utf8(1)->canonical(1)->pretty(1)->encode($data);

    # Atomic replace: readers never see a half-written connect.pl
    my $tmp = "$file.$$.tmp";
    if ( open my $fh, '>', $tmp ) {
        print $fh $json;
        close $fh;
        chmod 0600, $tmp;
        return 1 if $self->os_atomic_rename( $tmp, $file );
        unlink $tmp;
    }
    return 0;
}

# my $sess_path = $adb->session_file($token);
# ---------------------------------------------------------------------
sub session_file {
    my ( $self, $token ) = @_;
    return '' unless defined $token && length $token;
    my $session_dir = $self->path('session_dir') || ( ( $self->path('dbase_dir') || "." ) . "/session" );
    return "$session_dir/cli_$token";
}

# my $token = $adb->generate_token();
# ---------------------------------------------------------------------
sub generate_token {
    my ($self) = @_;
    for ( 1 .. 1000 ) {
        my $token = sprintf( "%04d", _random_int(9000) + 1000 );
        my $sf = $self->session_file($token);
        next if $sf && -f $sf;
        my $cf = ".amberdb/session/sess_$token";
        next if -f $cf;
        return $token;
    }
    return sprintf( "%04d", _random_int(9000) + 1000 );
}

sub _load_session {
    my ( $self, $token ) = @_;
    return undef unless defined $token && length $token;
    my @files = ( $self->session_file($token), ".amberdb/session/sess_$token" );

    for my $sf (@files) {
        next unless $sf && -f $sf;
        if ( open my $fh, '<', $sf ) {
            local $/;
            my $raw = <$fh>;
            close $fh;
            if ( $raw && $raw =~ /^\s*\{/ ) {
                require JSON::PP;
                my $jdata = eval { JSON::PP::decode_json($raw) };
                return $jdata if $jdata && ref($jdata) eq 'HASH';
            }
        }
    }
    return undef;
}

sub _save_session {
    my ( $self, $token, $data ) = @_;
    return unless defined $token && length $token;
    my $sf = $self->session_file($token);
    return unless $sf;

    my ($dir) = $sf =~ m{^(.+)[/\\][^/\\]+$};
    $self->make_path($dir) if $dir && !$self->dir_exist($dir);

    require JSON::PP;
    my $json = JSON::PP::encode_json($data);

    if ( open my $fh, '>', $sf ) {
        print $fh $json;
        close $fh;
        chmod 0600, $sf;
    }

    # Also sync local .amberdb/session/sess_$token
    my $local_dir = ".amberdb/session";
    if ( !-d $local_dir ) {
        $self->make_path($local_dir);
        chmod 0700, $local_dir;
    }
    my $local_file = "$local_dir/sess_$token";
    if ( open my $lfh, '>', $local_file ) {
        print $lfh $json;
        close $lfh;
        chmod 0600, $local_file;
    }

    return 1;
}

sub _delete_session {
    my ( $self, $token ) = @_;
    return unless defined $token && length $token;
    my $sf = $self->session_file($token);
    unlink $sf if $sf && -f $sf;
    my $local_file = ".amberdb/session/sess_$token";
    unlink $local_file if -f $local_file;
}

# my $val_or_token = $adb->connect([$key | %args]);
# ---------------------------------------------------------------------
sub connect {
    my ( $self, @args ) = @_;

    # 1. Single scalar argument: attribute getter -> $adb->connect('database')
    if ( @args == 1 && !ref( $args[0] ) ) {
        my $k = $args[0];
        $k = 'database' if $k eq 'dbase' || $k eq 'dbname';
        $k = 'username' if $k eq 'user'  || $k eq 'usr';
        $k = 'password' if $k eq 'pass'  || $k eq 'passwd';
        return $self->{_connect}->{$k} // '';
    }

    # If called with no args and already connected with valid token, return active token
    if ( !@args && defined $self->{_connect}->{token} && length $self->{_connect}->{token} ) {
        return $self->{_connect}->{token};
    }

    # 2. Connection / Authentication Action -> $adb->connect(%args) or $adb->connect()
    my %opts = ( @args == 1 && ref( $args[0] ) eq 'HASH' ) ? %{ $args[0] } : @args;

    my $token    = delete $opts{token}    // delete $opts{tok};
    my $database = delete $opts{database} // delete $opts{dbase} // delete $opts{dbname} // delete $opts{db} // $self->{_connect}->{database};
    my $username = delete $opts{username} // delete $opts{user}  // delete $opts{usr}    // $self->{_connect}->{username};
    my $password = delete $opts{password} // delete $opts{pass}  // delete $opts{passwd}  // $self->{_connect}->{password};

    # Sub-case A: Resume session via token
    if ( defined $token && length $token ) {
        my $sess = $self->_load_session($token);
        if ( $sess && ref($sess) eq 'HASH' ) {
            $self->{_connect}->{token}    = $token;
            $self->{_connect}->{database} = $sess->{connect}->{database} // $sess->{database} // $self->{_connect}->{database} // '';
            $self->{_connect}->{username} = $sess->{connect}->{username} // $sess->{username} // $self->{_connect}->{username} // 'user_system';
            $self->{_connect}->{password} = $sess->{connect}->{password} // $sess->{password} // '';
            $self->{_cfg}->{user}         = $self->{_connect}->{username};
            return $token;
        }
        return undef;
    }

    # Sub-case B: Authenticate credentials & generate session token
    my $connect_cfg = $self->_load_connect_config();

    # Database default if not specified in connect
    if ( !defined $database || !length $database ) {
        if ( $connect_cfg && $connect_cfg->{database} ) {
            $database = $connect_cfg->{database};
        }
        else {
            $database = 'amberdb';
        }
    }


    $username //= 'cli';
    $password //= '';

    # Bootstrap connect.pl on first connection if missing or empty
    if ( !$connect_cfg || !ref($connect_cfg->{users}) || !keys %{ $connect_cfg->{users} } ) {
        # keep identity fields (instance_id, ramdisk_key, ramdisk_path) written by ramdisk_resolve
        $connect_cfg = {
            %{ $connect_cfg || {} },
            database   => $database,
            created_at => time(),
            users      => {
                $username => {
                    shadow => ( defined $password && length $password ) ? $self->hash_password($password) : '',
                    role   => 'admin',
                },
                web => {
                    shadow => '',
                    role   => 'web',
                },
                cli => {
                    shadow => '',
                    role   => 'cli',
                },
            },
        };
        $self->_save_connect_config($connect_cfg);
    }
    else {
        # Check database mismatch if specified
        if ( $connect_cfg->{database} && $database && lc($connect_cfg->{database}) ne lc($database) ) {
            croak "[AMBERDB_AUTH_ERROR] Database mismatch: requested '$database' but store is '$connect_cfg->{database}'";
        }
        $database = $connect_cfg->{database} if $connect_cfg->{database};

        # Check user
        my $user_info = $connect_cfg->{users}->{$username};
        if ( !$user_info ) {
            croak "[AMBERDB_AUTH_ERROR] User '$username' not authorized for database '$database'";
        }

        # Auto-upgrade plain text password in connect.pl to shadow if present
        if ( exists $user_info->{password} && defined $user_info->{password} && length $user_info->{password} ) {
            my $plain = delete $user_info->{password};
            $user_info->{shadow} = $self->hash_password($plain);
            $self->_save_connect_config($connect_cfg);
        }

        # Password check:
        # If both shadow and password are empty/missing: passwordless access allowed (local trust / backwards compat)
        my $shadow = $user_info->{shadow} // '';
        if ( length $shadow ) {
            if ( !defined $password || !length $password ) {
                croak "[AMBERDB_AUTH_ERROR] Password required for user '$username'";
            }
            if ( !$self->verify_password( $password, $shadow ) ) {
                croak "[AMBERDB_AUTH_ERROR] Invalid password for user '$username'";
            }
            # Auto-upgrade legacy sha256$ shadow to PBKDF2-HMAC-SHA256 on successful login
            if ( $shadow =~ /^sha256\$/ ) {
                $user_info->{shadow} = $self->hash_password($password);
                $self->_save_connect_config($connect_cfg);
            }
        }
    }

    # Authentication successful: issue token
    my $new_token = $self->generate_token();
    $self->{_connect}->{database} = $database;
    $self->{_connect}->{username} = $username;
    $self->{_connect}->{password} = $password;
    $self->{_connect}->{token}    = $new_token;
    $self->{_cfg}->{user}         = $username;

    # Save session
    my $sess_data = {
        token      => $new_token,
        created_at => time(),
        updated_at => time(),
        connect    => {
            database => $database,
            username => $username,
        },
        path       => { %{ $self->path() } },
        cfg        => { %{ $self->config() } },
    };
    $self->_save_session( $new_token, $sess_data );

    return $new_token;
}

sub disconnect {
    my ( $self, $token ) = @_;
    $token //= $self->{_connect}->{token};
    if ( defined $token && length $token ) {
        $self->_delete_session($token);
    }
    $self->{_connect}->{token}    = '';
    $self->{_connect}->{password} = '';
    return 1;
}

# ============================================================================
# USER MANAGEMENT METHODS (connect.pl API)
# ============================================================================

sub user_add {
    my ( $self, $username, $password, %opts ) = @_;
    croak "Username required" unless defined $username && length $username;

    my $cfg = $self->_load_connect_config() // { database => $self->connect('database') || 'amberdb', users => {} };
    $cfg->{users} //= {};

    my $shadow = ( defined $password && length $password ) ? $self->hash_password($password) : '';
    $cfg->{users}->{$username} = {
        shadow     => $shadow,
        role       => $opts{role} // 'user',
        created_at => time(),
    };
    $self->_save_connect_config($cfg);
    return 1;
}

sub user_passwd {
    my ( $self, $username, $password ) = @_;
    croak "Username required" unless defined $username && length $username;

    my $cfg = $self->_load_connect_config();
    croak "Database connection config not found" unless $cfg && $cfg->{users}->{$username};

    $cfg->{users}->{$username}->{shadow} = ( defined $password && length $password ) ? $self->hash_password($password) : '';
    $cfg->{users}->{$username}->{updated_at} = time();
    $self->_save_connect_config($cfg);
    return 1;
}

sub user_del {
    my ( $self, $username ) = @_;
    croak "Username required" unless defined $username && length $username;

    my $cfg = $self->_load_connect_config();
    return 0 unless $cfg && exists $cfg->{users}->{$username};

    delete $cfg->{users}->{$username};
    $self->_save_connect_config($cfg);
    return 1;
}

sub user_list {
    my ($self) = @_;
    my $cfg = $self->_load_connect_config();
    return () unless $cfg && ref($cfg->{users}) eq 'HASH';

    my @list;
    for my $u ( sort keys %{ $cfg->{users} } ) {
        my $ud = $cfg->{users}->{$u};
        push @list, {
            username     => $u,
            role         => $ud->{role} // 'user',
            has_password => ( defined $ud->{shadow} && length $ud->{shadow} ) ? 1 : 0,
            created_at   => $ud->{created_at} // 0,
        };
    }
    return @list;
}

sub user_verify {
    my ( $self, $username, $password ) = @_;
    return 0 unless defined $username && length $username;

    my $cfg = $self->_load_connect_config();
    return 0 unless $cfg && ref($cfg->{users}) eq 'HASH';

    my $ud = $cfg->{users}->{$username};
    return 0 unless $ud;

    my $shadow = $ud->{shadow} // '';
    return 1 if !length($shadow);    # Passwordless allowed
    return 0 unless defined $password && length $password;
    return $self->verify_password( $password, $shadow );
}

1;
