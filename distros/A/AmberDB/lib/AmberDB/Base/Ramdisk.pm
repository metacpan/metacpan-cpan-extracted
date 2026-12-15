package AmberDB::Base::Ramdisk;

use 5.016;
use warnings;
use Carp qw(croak cluck);
use Cwd qw(abs_path);
use Digest::MD5 qw(md5_hex);
use Digest::SHA qw(sha256_hex);
use File::Spec ();
use Fcntl qw(:flock);
use AmberDB::Base::OS;

our $VERSION = '5.26.7';
my $CREATED  = '2026-08-11';

our %RAMDISK_TIERS = (
    '0'            => 0,
    'none'         => 0,
    'off'          => 0,
    'disk'         => 0,
    'disabled'     => 0,

    '1'            => 1,
    'index'        => 1,
    'indexes'      => 1,
    'indices'      => 1,
    'hybrid'       => 1,

    '2'            => 2,
    'dual'         => 2,
    'full'         => 2,
    'all'          => 2,
    'mirror'       => 2,
    'mirrored'     => 2,

    '3'            => 3,
    'temp'         => 3,
    'temporary'    => 3,
    'volatile'     => 3,
    'ephemeral'    => 3,
    'ram_only'     => 3,
    'memory_only'  => 3,

    '4'            => 4,
    'async'        => 4,
    'sync'         => 4,
    'delay'        => 4,
    'delayed'      => 4,
    'write_behind' => 4,
    'writeback'    => 4,
);

our %RM_DIR = (
	windows => "R:",
	linux   => "/dev/shm",
	macos   => "/Volumes",
);

sub normalize_ramdisk_tier {
    my ( $self, $val ) = @_;
    return 0 unless defined $val && length $val;
    my $key = lc("$val");
    $key =~ s/^\s+|\s+$//g;
    return exists $RAMDISK_TIERS{$key} ? $RAMDISK_TIERS{$key} : ( $key =~ /^\d+$/ ? int($key) : 0 );
}

# ============================================================================
# AmberDB Native .db and .inx RAM-Disk (Linux tmpfs / macOS APFS / Windows ImDisk) Engine
# Purely dedicated to physical RAM-Disk file-based acceleration
# ============================================================================

# Resolves root directory for ramdisk storage (typically mounted as tmpfs / APFS / ImDisk)
sub ramdisk_dir {
    my ($self) = @_;
    return "" unless $self->ramdisk_is_mounted();
    return $self->path('ramdisk_dir') // "";
}

# Backwards compatibility path accessors (returns empty string if RAM-disk is unmounted)
sub ramdisk_tbl_dir {
    my ($self) = @_;
    return "" unless $self->ramdisk_is_mounted();
    return $self->{_path}->{table_rdir} // $self->path('table_rdir') // "";
}

sub ramdisk_lock_dir {
    my ($self) = @_;
    return "" unless $self->ramdisk_is_mounted();
    return $self->{_path}->{lock_dir} || $self->path('lock_dir') || "";
}

sub ramdisk_schema_dir {
    my ($self) = @_;
    return "" unless $self->ramdisk_is_mounted();
    return $self->{_path}->{schema_rdir} // $self->path('schema_rdir') // "";
}

sub ramdisk_session_dir {
    my ($self) = @_;
    return "" unless $self->ramdisk_is_mounted();
    return $self->{_path}->{session_dir} || $self->path('session_dir') || "";
}

# Returns 1 if RAM-disk is mounted and ready, 0 otherwise.
# In list context, returns ($is_mounted, $mount_desc, $active_ramdisk_dir, $sys_info).
# Checks cache('ramdisk', 'is_mounted'); if undef, calls ramdisk_setup to initialize.
# ------------------------------------------------
sub ramdisk_is_mounted {
    my ( $self ) = @_;

    my $is_mounted = $self->get_cache( 'ramdisk', 'is_mounted' );

    # run ramdisk_setup
    if ( !defined $is_mounted ) {
        my $info = $self->ramdisk_setup();
        $is_mounted = $info->{is_mounted};
    }
    return $is_mounted;
}

# Pure, side-effect-free path canonicalization and 12-hex RAM-disk key derivation.
# Used by both ramdisk_resolve() and read-only get_path() class/instance calls.
# ------------------------------------------------
sub _ramdisk_canonical_key {
    my ( $self, $raw_dir ) = @_;

    require AmberDB::Base unless AmberDB::Base->can('_resolve_full_path');
    my $dbase_dir = AmberDB::Base->_resolve_full_path($raw_dir);
    my $path      = abs_path($dbase_dir);
    if ( !defined $path ) {
        my $probe = $dbase_dir;
        my @tail;
        while ( length $probe && !-e $probe ) {
            my $parent = $probe;
            $parent =~ s{[/\\][^/\\]+$}{};
            last if $parent eq $probe;
            my $leaf = substr( $probe, length($parent) );
            $leaf =~ s{^[/\\]+}{};
            unshift @tail, $leaf if length $leaf;
            $probe = length $parent ? $parent : '/';
            $probe .= '/' if $probe =~ m{^[A-Za-z]:$};
        }
        my $base = ( length $probe && -e $probe ) ? abs_path($probe) : undef;
        croak "[AMBERDB_RAMDISK_ERROR] dbase_dir not found: $dbase_dir" unless defined $base;
        $base =~ s{(?<=[^:/\\])[/\\]+$}{};
        $path = @tail ? ( $base =~ m{[/\\]$} ? $base . join( '/', @tail ) : join( '/', $base, @tail ) ) : $base;
    }
    $path = Cygwin::posix_to_win_path($path) if AmberDB::Base::OS::os_is_msys();
    $path =~ tr{\\}{/};
    $path =~ s{(?<=.)/+$}{};
    $path = lc $path if AmberDB::Base::OS::os_is_win_shell();

    my $key = substr( sha256_hex($path), 0, 12 );
    return wantarray ? ( $path, $key ) : $key;
}

# Pure, read-only RAM-disk root resolver (never creates dirs, .origin, or connect.pl).
# Returns resolved RAM-disk root path when mounted/test-enabled, or '' otherwise.
# ------------------------------------------------
sub _ramdisk_dir_readonly {
    my ( $self, $dbase_dir, $opts ) = @_;
    $opts = {} unless ref($opts) eq 'HASH';

    my $os = AmberDB::Base::OS::os_platform();

    if ( defined $ENV{AMBERDB_TEST_RAMDISK} && $ENV{AMBERDB_TEST_RAMDISK} eq '0' ) {
        return '';
    }
    elsif ( $ENV{AMBERDB_TEST_RAMDISK} ) {
        my $rdir = '';
        if ( $ENV{AMBERDB_TEST_RAMDISK} ne '1' ) {
            $rdir = $ENV{AMBERDB_TEST_RAMDISK};
        }
        elsif ( defined $opts->{ramdisk_dir} && length $opts->{ramdisk_dir} ) {
            $rdir = $opts->{ramdisk_dir};
        }
        else {
            my $rm_base  = $opts->{ramdisk_base};
            my $chk_base = $rm_base;
            $chk_base .= '/' if defined $chk_base && $os eq 'windows' && $chk_base =~ /^[a-zA-Z]:$/;
            $rm_base = File::Spec->tmpdir() unless defined $rm_base && length $rm_base && -d $chk_base;
            my ( undef, $key ) = $self->_ramdisk_canonical_key($dbase_dir);
            $rdir = "$rm_base/amberdb_$key";
        }
        $rdir =~ s{[\\/]+$}{} if length $rdir;
        return $rdir;
    }

    my $_path_is_ram = sub {
        my ($p) = @_;
        return 0 unless defined $p && length $p;
        if ( $os eq 'windows' ) {
            my $chk = $p;
            $chk .= '/' if $chk =~ /^[a-zA-Z]:$/;
            return ( $p =~ /^[rR]:/i || $p =~ m{^/[rR]/}i ) && -d $chk;
        }
        elsif ( $os eq 'linux' ) {
            return ( $p =~ m{^/dev/shm(?:/|$)} ) && -d $p;
        }
        elsif ( $os eq 'macos' ) {
            return ( $p =~ m{^/Volumes/} ) && -d $p;
        }
        return 0;
    };

    my $configured_rdir = $opts->{ramdisk_dir} // '';
    if ( length $configured_rdir && $configured_rdir ne $dbase_dir ) {
        if ( $_path_is_ram->($configured_rdir) ) {
            $configured_rdir =~ s{[\\/]+$}{};
            return $configured_rdir;
        }
        return '';
    }

    my $rm_base = $opts->{ramdisk_base} || $RM_DIR{$os};
    if ( defined $rm_base && length $rm_base ) {
        my $rm_base_check = $rm_base;
        $rm_base_check .= '/' if $os eq 'windows' && $rm_base_check =~ /^[a-zA-Z]:$/;
        if ( $os eq 'macos' ) {
            my ( undef, $key ) = $self->_ramdisk_canonical_key($dbase_dir);
            my $target_rdir = "$rm_base/amberdb_$key";
            if ( -d $target_rdir && -w $target_rdir ) {
                $target_rdir =~ s{[\\/]+$}{};
                return $target_rdir;
            }
        }
        elsif ( -d $rm_base_check ) {
            my ( undef, $key ) = $self->_ramdisk_canonical_key($dbase_dir);
            my $target_rdir = "$rm_base/amberdb_$key";
            $target_rdir =~ s{[\\/]+$}{};
            return $target_rdir;
        }
    }

    return '';
}

# my $dir = $adb->ramdisk_resolve($rm_base);
# Returns the RAM-disk directory of this database: "$rm_base/amberdb_<12 hex of sha256(canonical dbase_dir)>".
# Identity is path based, so databaseid is not needed and one path can never share a RAM-disk with another.
# - config/connect.pl keeps instance_id, ramdisk_key and ramdisk_path (only when config/ is writable).
# - "$dir/.origin" on the RAM-disk keeps the same instance_id and path as a cross-check.
# - Directory moved: the old RAM-disk dir (same instance_id) is renamed to the new key, nothing is lost.
# - Directory copied (original still alive with same instance_id): copy gets a new instance_id and a fresh RAM-disk.
# - A RAM-disk dir that belongs to another instance (stale or colliding) croaks, never reused.
# ------------------------------------------------
sub ramdisk_resolve {
    my ( $self, $rm_base ) = @_;

    my ( $path, $key ) = $self->_ramdisk_canonical_key( $self->path('dbase_dir') );
    my $target = "$rm_base/amberdb_$key";

    require JSON::PP;
    my $read = sub {
        my ($file) = @_;
        open my $fh, '<', $file or return {};
        local $/;
        my $data = eval { JSON::PP::decode_json( scalar <$fh> ) };
        return ref($data) eq 'HASH' ? $data : {};
    };

    my $id  = '';
    my $cfg = {};
    my ($cfg_dir) = $self->_connect_file() =~ m{^(.+)[/\\][^/\\]+$};
    my $persist   = -d $cfg_dir && -w $cfg_dir;
    my $lock;

    if ($persist) {
        open $lock, '>>', "$cfg_dir/instance.lock" or croak "[AMBERDB_RAMDISK_ERROR] cannot open $cfg_dir/instance.lock: $!";
        flock( $lock, LOCK_EX );

        $cfg = $self->_load_connect_config() || {};
        $id  = $cfg->{instance_id} || unpack( 'H*', AmberDB::Base::Connect::_random_bytes(16) );

        my $old = $cfg->{ramdisk_key} // '';
        my $old_dir = "$rm_base/amberdb_$old";
        if ( length $old && $old ne $key && -d $old_dir && !-e $target && ( $read->("$old_dir/.origin")->{instance_id} // '' ) eq $id ) {
            my $old_path = $cfg->{ramdisk_path} // '';
            if ( length $old_path && ( $read->("$old_path/config/connect.pl")->{instance_id} // '' ) eq $id ) {
                $id = unpack( 'H*', AmberDB::Base::Connect::_random_bytes(16) );
            }
            else {
                $self->os_atomic_rename( $old_dir, $target ) or croak "[AMBERDB_RAMDISK_ERROR] cannot rename $old_dir to $target: $!";
            }
        }
    }

    my $mark = $read->("$target/.origin");
    if ( keys %$mark ) {
        my $same = length( $mark->{instance_id} // '' ) && length $id
          ? $mark->{instance_id} eq $id
          : ( $mark->{path} // '' ) eq $path;
        croak "[AMBERDB_RAMDISK_ERROR] $target belongs to another database ($mark->{path}); remove it if it is stale" unless $same;
    }

    if ($persist) {
        my %want = ( instance_id => $id, ramdisk_key => $key, ramdisk_path => $path );
        if ( grep { ( $cfg->{$_} // '' ) ne $want{$_} } keys %want ) {
            @{$cfg}{ keys %want } = values %want;
            $self->_save_connect_config($cfg) or croak "[AMBERDB_RAMDISK_ERROR] cannot write " . $self->_connect_file();
        }
    }

    my $old_umask = umask(0000);
    my $made      = eval { $self->make_path($target); chmod 0777, $target; 1 };
    umask($old_umask);

    if ( $made && ( ( $mark->{instance_id} // '' ) ne $id || ( $mark->{path} // '' ) ne $path ) ) {
        open my $fh, '>', "$target/.origin" or croak "[AMBERDB_RAMDISK_ERROR] cannot write $target/.origin: $!";
        print $fh JSON::PP->new->utf8->canonical->encode( { instance_id => $id, path => $path, database => $self->{_connect}->{database} // '' } );
        close $fh;
    }

    return $target;
}

# my $info = $adb->ramdisk_setup([$tableid], [%opts]);
# Sets up RAM-disk paths, mount diagnostics, and creates subdirectories in RAM-disk.
# Evaluates %RM_DIR; the RAM-disk directory is keyed by the canonical dbase_dir path (see ramdisk_resolve).
# When unmounted, sets ramdisk_dir and all *_rdir to empty strings (strict zero-fallback).
# Sets is_mounted (1 or 0) and stores mount status.
# If optional $tableid is provided and mounted, preloads/ensures the table on RAM-disk.
# ------------------------------------------------
sub ramdisk_setup {
    my ( $self, @args ) = @_;

    my $tableid;
    my %opts;

    if ( @args == 1 && ref( $args[0] ) eq 'HASH' ) {
        %opts = %{ $args[0] };
    }
    elsif ( @args % 2 != 0 ) {
        $tableid = shift @args;
        %opts    = @args;
    }
    elsif (@args) {
        %opts = @args;
    }

    my $dbase_dir = $self->path('dbase_dir') || ".";
    my $os        = AmberDB::Base::OS::os_platform();
    my $bin_dir   = "$dbase_dir/../bin";
    my $helper_pl = "$bin_dir/amberdb_cli.pl";
    my $disk_size = $self->config('ramdisk_size') // '512M';
    my $sys       = {
        os           => $os,
        script_pl    => $helper_pl,
        script_bat   => "$bin_dir/setup_windows.bat",
        instructions => $os eq 'windows'
          ? "Run as Administrator: bin\\setup_windows.bat start $disk_size"
          : "Linux (/dev/shm) and macOS (/Volumes) use in-memory RAM storage automatically",
    };

    my $is_mounted  = 0;
    my $mount_desc  = "Local Storage (No RAM-disk active)";
    my $ramdisk_dir = '';

    # 1. Test environment simulation override
    if ( defined $ENV{AMBERDB_TEST_RAMDISK} && $ENV{AMBERDB_TEST_RAMDISK} eq '0' ) {
        $ramdisk_dir = '';
        $is_mounted  = 0;
        $mount_desc  = "Local Storage (No RAM-disk active)";
    }
    elsif ( $ENV{AMBERDB_TEST_RAMDISK} ) {
        if ( $ENV{AMBERDB_TEST_RAMDISK} ne '1' ) {
            $ramdisk_dir = $ENV{AMBERDB_TEST_RAMDISK};
        }
        elsif ( $opts{ramdisk_dir} || $self->path('ramdisk_dir') ) {
            $ramdisk_dir = $opts{ramdisk_dir} || $self->path('ramdisk_dir');
        }
        else {
            my $rm_base = $opts{ramdisk_base};
            my $chk_base = $rm_base;
            $chk_base .= '/' if defined $chk_base && $os eq 'windows' && $chk_base =~ /^[a-zA-Z]:$/;
            $rm_base = File::Spec->tmpdir() unless defined $rm_base && length $rm_base && -d $chk_base;
            $ramdisk_dir = $self->ramdisk_resolve($rm_base);
        }
        if ( length $ramdisk_dir ) {
            $ramdisk_dir =~ s{[\\/]+$}{};
            $is_mounted = 1;
            $mount_desc = "Test RAM-Disk Emulation ($ramdisk_dir)";
        }
        else {
            $is_mounted = 0;
            $mount_desc = "Local Storage (No RAM-disk active)";
        }
    }
    # 2. Check explicit ramdisk_dir or OS RAM-disk mount base from %RM_DIR
    else {
        my $rm_base = $opts{ramdisk_base} || $RM_DIR{$os};
        my $configured_rdir = $opts{ramdisk_dir} || $self->path('ramdisk_dir');

        # Helper to verify if a candidate path actually resides on the OS RAM-disk
        my $_path_is_ram = sub {
            my ($p) = @_;
            return 0 unless defined $p && length $p;
            if ( $os eq 'windows' ) {
                my $chk = $p;
                $chk .= '/' if $chk =~ /^[a-zA-Z]:$/;
                return ( $p =~ /^[rR]:/i || $p =~ m{^/[rR]/}i ) && -d $chk;
            }
            elsif ( $os eq 'linux' ) {
                return ( $p =~ m{^/dev/shm(?:/|$)} ) && -d $p;
            }
            elsif ( $os eq 'macos' ) {
                return ( $p =~ m{^/Volumes/} ) && -d $p;
            }
            return 0;
        };

        if ( length $configured_rdir && $configured_rdir ne $dbase_dir ) {
            if ( $_path_is_ram->($configured_rdir) ) {
                $ramdisk_dir = $configured_rdir;
                $is_mounted  = 1;
            }
        }
        elsif ( defined $rm_base && length $rm_base ) {
            my $rm_base_check = $rm_base;
            $rm_base_check .= '/' if $os eq 'windows' && $rm_base_check =~ /^[a-zA-Z]:$/;
            if ( $os eq 'macos' ) {
                # On macOS, /Volumes is root-owned and holds mount points.
                # An APFS/HFS+ RAM-disk is only considered mounted if the volume
                # directory already exists and is writable.
                my $target_rdir = $self->ramdisk_resolve($rm_base);
                if ( -d $target_rdir && -w $target_rdir ) {
                    $ramdisk_dir = $target_rdir;
                    $is_mounted  = 1;
                }
            }
            elsif ( -d $rm_base_check ) {
                $ramdisk_dir = $self->ramdisk_resolve($rm_base);
                $is_mounted  = 1;
            }
        }

        if ($is_mounted) {
            $ramdisk_dir =~ s{[\\/]+$}{};
            $mount_desc  = ( $os eq 'windows' ) ? "ImDisk RAM-Disk on R: (Windows)"
                         : ( $os eq 'macos' )   ? "APFS RAM-Disk on $rm_base (macOS)"
                         : "tmpfs mountpoint on $rm_base (Linux)";
        }
        else {
            $ramdisk_dir = '';
            $is_mounted  = 0;
            $mount_desc  = "Local Storage (No RAM-disk active)";
        }
    }

    # Populate paths and subdirectories
    my ( $tbl_dir, $schema_dir, $config_dir, $lock_dir, $session_dir, $tbl_rdir, $schema_rdir, $config_rdir, $shmem_dir );

    if ($is_mounted) {
        $tbl_dir    = $self->path('table_dir')  || "$dbase_dir/table";
        $schema_dir = $self->path('schema_dir') || "$dbase_dir/schema";
        $config_dir = $self->path('config_dir') || "$dbase_dir/config";

        $tbl_rdir    = $opts{table_rdir}  || "$ramdisk_dir/table";
        $schema_rdir = $opts{schema_rdir} || "$ramdisk_dir/schema";
        $config_rdir = $opts{config_rdir} || "$ramdisk_dir/config";
        $lock_dir    = "$ramdisk_dir/lock";
        $session_dir = "$ramdisk_dir/session";
        $shmem_dir   = "$ramdisk_dir/shmem";

        $self->path(
            ramdisk_dir => $ramdisk_dir,
            table_rdir  => $tbl_rdir,
            schema_rdir => $schema_rdir,
            config_rdir => $config_rdir,
            lock_dir    => $lock_dir,
            session_dir => $session_dir,
            shmem_dir   => $shmem_dir,
        );

        my $old_umask = umask(0000);
        my $make_ok = eval {
            for my $dir ( $ramdisk_dir, $tbl_rdir, $schema_rdir, $config_rdir, $lock_dir, $session_dir, $shmem_dir, "$ramdisk_dir/journal" ) {
                $self->make_path($dir);
                chmod 0777, $dir if -d $dir;
            }
            1;
        };
        umask($old_umask);
        if ( !$make_ok ) {
            $is_mounted  = 0;
            $ramdisk_dir = '';
            $mount_desc  = "Local Storage (No RAM-disk active)";
        }
    }

    if (!$is_mounted) {
        # Strict zero-fallback: when unmounted, all *_rdir paths are empty and removed.
        $tbl_dir     = $self->path('table_dir')   || "$dbase_dir/table";
        $schema_dir  = $self->path('schema_dir')  || "$dbase_dir/schema";
        $config_dir  = $self->path('config_dir')  || "$dbase_dir/config";
        $lock_dir    = $self->path('lock_dir')    || "$dbase_dir/lock";
        $session_dir = $self->path('session_dir') || "$dbase_dir/session";

        $tbl_rdir    = '';
        $schema_rdir = '';
        $config_rdir = '';
        $shmem_dir   = '';

        $self->path(
            ramdisk_dir => '',
            table_rdir  => '',
            schema_rdir => '',
            config_rdir => '',
            lock_dir    => $lock_dir,
            session_dir => $session_dir,
        );
        delete $self->{_path}->{shmem_dir};
        delete $self->{_path}->{ramdisk_dir};
        delete $self->{_path}->{table_rdir};
        delete $self->{_path}->{schema_rdir};
        delete $self->{_path}->{config_rdir};
    }

    # Record mount status in cache and config
    $self->set_cache(
        'ramdisk', 'mount',
        {
            ramdisk_dir => $ramdisk_dir,
            is_mounted  => $is_mounted ? 1 : 0,
            mount_desc  => $mount_desc,
            sys         => $sys,
        }
    );
    if ($is_mounted) {
        $self->config(
            ramdisk_dir     => $ramdisk_dir,
            table_rdir      => $tbl_rdir,
            schema_rdir     => $schema_rdir,
            config_rdir     => $config_rdir,
            ramdisk_mounted => 1,
        );
    }
    else {
        $self->config(
            ramdisk_dir     => '',
            table_rdir      => '',
            schema_rdir     => '',
            config_rdir     => '',
            ramdisk_mounted => 0,
        );
    }

    my $tbl_res = '';
    if ( defined $tableid && length $tableid && $is_mounted ) {
        $tbl_res = $self->ramdisk_ensure($tableid) // '';
    }

    $disk_size = $self->config('ramdisk_size') // '512M';

    $self->set_cache("ramdisk", "is_mounted", $is_mounted);
    
    return {
        os           => $sys->{os},
        table        => $tbl_res,
        ramdisk_dir  => $is_mounted ? $self->path('ramdisk_dir') : '',
        table_dir    => $tbl_dir,
        lock_dir     => $self->path('lock_dir'),
        session_dir  => $self->path('session_dir'),
        schema_dir   => $schema_dir,
        config_dir   => $config_dir,
        table_rdir   => $tbl_rdir,
        schema_rdir  => $schema_rdir,
        config_rdir  => $config_rdir,
        shmem_dir    => $is_mounted ? ( $self->path('shmem_dir') // '' ) : '',
        ramdisk_size => $disk_size,
        is_mounted   => $is_mounted,
        mount_desc   => $mount_desc,
        script_pl    => $sys->{script_pl},
        script_bat   => $sys->{script_bat},
        instructions => $sys->{instructions},
    };
}

# my $ramdisk_path = $adb->ramdisk_path($tableid, [$with_ext]);
# Symmetric counterpart to table_path($tableid, [$with_ext]).
# Resolves root directory and base path for table in ramdisk/table/$tableid.
# Supports custom table_dir (e.g. table_dir => 'siparis', table_dir => '').
# ------------------------------------------------
sub ramdisk_path {
    my ( $self, $tableid, $with_ext ) = @_;

    $tableid = $self->sanitize_table($tableid);
    return "" unless defined $tableid && length $tableid;

    my $ramdisk_dir = $self->ramdisk_dir or return "";
    my $table_info  = $self->table_info($tableid);

    my $target_dir;
    if ( $table_info && exists $table_info->{table_dir} ) {
        my $tdir = $table_info->{table_dir};
        if ( defined $tdir && length $tdir ) {
            $tdir =~ s{^[\\/]+|[\\/]+$}{}g;
            $target_dir = "$ramdisk_dir/$tdir";
        }
        else {
            $target_dir = $ramdisk_dir;
        }
        $self->make_path($target_dir);
    }
    else {
        $target_dir = $self->{_path}->{table_rdir} || $self->path('table_rdir') || "$ramdisk_dir/table";
    }

    my $target  = "$target_dir/$tableid";

    return $target . ( $with_ext ? ".$self->{db_ext}" : "" );
}

# Returns target ramdisk file path (.db for records, .inx for meta/indexes)
sub ramdisk_file_for {
    my ( $self, $tableid, $key, $type ) = @_;

    $tableid = $self->sanitize_table($tableid);
    return unless defined $tableid && length $tableid;

    my $base_path = $self->ramdisk_path($tableid) or return;

    my $ext;
    if ( defined $type && $type ne '' ) {
        $ext = $type;
    }
    else {
        my $table_info = $self->table_info($tableid);
        my $is_simple  = $self->config('use_simple') || ( $table_info && $table_info->{use_simple} );

        if ( $is_simple || ( defined $key && $key =~ /^\d+$/ ) ) {
            $ext = $self->{db_ext} // 'db';
        }
        else {
            $ext = 'inx';
        }
    }

    my $target = "${base_path}.${ext}";
    return $target;
}

# Checks TTL expiration on ramdisk file.
# Strictly evaluated ONLY for Tier 3 (use_ramdisk => 3). Tiers 1 and 2 never expire.
# Unlinks expired file and returns 0.
sub check_ramdisk_ttl {
    my ( $self, $tableid, $file_path ) = @_;
    return 1 unless -e $file_path;

    my $table_info  = $self->table_info($tableid);
    my $use_ramdisk = $table_info ? ( $table_info->{use_ramdisk} // 0 ) : 0;
    return 1 unless $use_ramdisk == 3;

    my $ttl = $table_info ? ( $table_info->{ramdisk_ttl} // 300 ) : 300;
    if ( defined $ttl && $ttl > 0 ) {
        my $mtime = ( stat($file_path) )[9];
        if ( defined $mtime && ( time() - $mtime ) > $ttl ) {
            $self->table_close($file_path);
            unlink $file_path;
            return 0;
        }
    }
    return 1;
}

my %RAMDISK_ENSURING;

# my $ramdisk_path = $adb->ramdisk_ensure($tableid);
# Ensures ramdisk for use_ramdisk => 1 or 2 is populated.
# Automatically triggers ramdisk_preload if files are absent.
# For Tier 3 (use_ramdisk => 3), checks TTL on RAM-disk .db without physical preloading.
# ------------------------------------------------
sub ramdisk_ensure {
    my ( $self, $tableid ) = @_;

    $tableid or return;
    return unless $self->ramdisk_is_mounted();
    return if $RAMDISK_ENSURING{$tableid};

    my $table_info  = $self->table_info($tableid);
    my $use_ramdisk = $table_info ? ( $table_info->{use_ramdisk} // 0 ) : 0;
    return unless $use_ramdisk;

    $RAMDISK_ENSURING{$tableid} = 1;

    my $ramdisk_path = $self->ramdisk_path($tableid);
    unless ( $ramdisk_path ) {
        delete $RAMDISK_ENSURING{$tableid};
        return;
    }

    # For use_ramdisk == 3: volatile pure RAM table.
    # Zero physical disk files, no preloading from physical disk!
    if ( $use_ramdisk == 3 ) {
        my $db_ext = $self->{db_ext} // 'db';
        my $ram_db = "$ramdisk_path.$db_ext";
        $self->check_ramdisk_ttl( $tableid, $ram_db );
        delete $RAMDISK_ENSURING{$tableid};
        return $ramdisk_path;
    }

    my $table_path   = $self->table_path($tableid);
    my $needs_preload = 0;

    # For use_ramdisk == 2 or 4: ensure .db is present in RAM-disk
    # Note: Tiers 1, 2, and 4 do not expire via TTL as they are synchronized with physical disk.
    if ( $use_ramdisk == 2 || $use_ramdisk == 4 ) {
        my $db_ext = $self->{db_ext} // 'db';
        my $src_db = "$table_path.$db_ext";
        my $ram_db = "$ramdisk_path.$db_ext";
        if ( -e $src_db && !-e $ram_db ) {
            $needs_preload = 1;
        }
    }

    # For use_ramdisk >= 1: ensure all secondary & lookup index files are present
    unless ($needs_preload) {
        for my $ext ( qw( inx fld src fac unq slg ajx ) ) {
            my $src_file = "$table_path.$ext";
            my $ram_file = "$ramdisk_path.$ext";
            if ( -e $src_file && !-e $ram_file ) {
                $needs_preload = 1;
                last;
            }
        }
    }

    if ($needs_preload) {
        $self->ramdisk_preload($tableid);
    }

    delete $RAMDISK_ENSURING{$tableid};
    return $ramdisk_path;
}

# my @data = $adb->ramdisk_read($tableid, $key, [$type]);
# Reads entry from ramdisk/$tableid.db (for numeric/records) or ramdisk/$tableid.inx (for meta/keys).
# ------------------------------------------------
sub ramdisk_read {
    my ( $self, $tableid, $key, $type ) = @_;

    $tableid or return;
    defined $key && $key ne '' or return;

    my $table_info = $self->table_info($tableid);
    my $use_ramdisk = $table_info ? ( $table_info->{use_ramdisk} // $table_info->{use_cache} // 0 ) : 0;
    return unless $use_ramdisk;

    $self->ramdisk_ensure($tableid);

    my $ramdisk_file = $self->ramdisk_file_for( $tableid, $key, $type ) or return;
    return unless -e $ramdisk_file;

    return unless $self->check_ramdisk_ttl( $tableid, $ramdisk_file );

    my $res = $self->recs_get( $ramdisk_file, $key );
    return unless $res && defined $res->{$key} && $res->{$key} ne '';

    # Sliding TTL refresh on successful read for Tier 3
    if ( $use_ramdisk == 3 ) {
        utime( undef, undef, $ramdisk_file );
    }

    return $self->db_decode( $res->{$key} );
}

# my $ok = $adb->ramdisk_write($tableid, $key, @records);
# Writes entry to ramdisk/$tableid.db (for numeric/records) or ramdisk/$tableid.inx (for meta/keys).
# ------------------------------------------------
sub ramdisk_write {
    my ( $self, $tableid, $key, @records ) = @_;

    $tableid or return;
    return unless $self->ramdisk_is_mounted();
    defined $key && $key ne '' or return;
    return unless @records;

    my $table_info = $self->table_info($tableid);
    my $use_ramdisk = $table_info ? ( $table_info->{use_ramdisk} // $table_info->{use_cache} // 0 ) : 0;
    return unless $use_ramdisk;

    my $ramdisk_file = $self->ramdisk_file_for( $tableid, $key ) or return;
    my $encoded_val  = $self->db_encode(@records);

    $self->recs_put( $ramdisk_file, [ $key, $encoded_val ] );
    return 1;
}

# my $ok = $adb->ramdisk_delete($tableid, [$key], [$type]);
# Invalidates entry from ramdisk/$tableid.db / .inx or removes entire table ramdisk files.
# ------------------------------------------------
sub ramdisk_delete {
    my ( $self, $tableid, $key, $type ) = @_;

    $tableid or return;
    return unless $self->ramdisk_is_mounted();

    my $table_info = $self->table_info($tableid);
    my $use_ramdisk = $table_info ? ( $table_info->{use_ramdisk} // $table_info->{use_cache} // 0 ) : 0;
    return unless $use_ramdisk;

    if ( defined $key && $key ne '' ) {
        my $ramdisk_file = $self->ramdisk_file_for( $tableid, $key, $type );
        if ( $ramdisk_file && -e $ramdisk_file ) {
            $self->recs_del( $ramdisk_file, $key );
        }
    }
    else {
        my $ramdisk_path = $self->ramdisk_path($tableid) or return;
        my $db_ext       = $self->{db_ext} // 'db';

        foreach my $ext ( $db_ext, qw( inx fld src fac unq slg ajx ) ) {
            my $file = "$ramdisk_path.$ext";
            if ( -e $file ) {
                $self->table_close($file);
                unlink $file;
            }
        }
    }

    return 1;
}

# my $ok = $adb->ramdisk_preload($tableid);
# Preloads records and metadata from table/ into ramdisk/ based on use_ramdisk (1: indexes, 2: data+indexes).
# Uses atomic temporary writes (.tmp.$$) to prevent multi-process race conditions.
# ------------------------------------------------
sub ramdisk_preload {
    my ( $self, $tableid ) = @_;

    $tableid or return;
    $tableid = $self->sanitize_table($tableid);
    return unless defined $tableid && length $tableid;
    return unless $self->ramdisk_is_mounted();

    my $table_info  = $self->table_info($tableid);
    my $use_ramdisk = $table_info ? ( $table_info->{use_ramdisk} // $table_info->{use_cache} // 0 ) : 0;
    return unless $use_ramdisk;
    return if $use_ramdisk == 3;

    my $tbl_dir = $self->{_path}->{table_rdir} || $self->path('table_rdir') or return;
    unless ( -d $tbl_dir ) {
        warn "[AMBERDB_RAMDISK] RAM-disk tables directory does not exist: $tbl_dir\n";
        return;
    }

    my $table_path   = $self->table_path($tableid);
    my $ramdisk_path = $self->ramdisk_path($tableid);
    my $db_ext       = $self->{db_ext} // 'db';

    my $_copy_atomic = sub {
        my ( $src_file, $dst_file ) = @_;
        return unless -e $src_file;

        require File::Copy;
        my $tmp_dst = "$dst_file.tmp.$$";
        unlink $tmp_dst if -e $tmp_dst;

        $self->table_close($src_file) if $self->{_db}->{$src_file};

        if ( File::Copy::copy( $src_file, $tmp_dst ) ) {
            $self->table_close($dst_file) if -e $dst_file && $self->{_db}->{$dst_file};
            unlink $dst_file if -e $dst_file;
            $self->os_atomic_rename( $tmp_dst, $dst_file );
        }
    };

    # 1. Preload data file .db only for use_ramdisk == 2 or 4
    if ( $use_ramdisk == 2 || $use_ramdisk == 4 ) {
        my $src_db = "$table_path.$db_ext";
        my $dst_db = "$ramdisk_path.$db_ext";
        $_copy_atomic->( $src_db, $dst_db );
    }

    # 2. Preload index & lookup files (.inx, .fld, .src, .fac, .unq, .slg, .ajx) for use_ramdisk >= 1 and != 3
    if ( $use_ramdisk >= 1 && $use_ramdisk != 3 ) {
        foreach my $ext ( qw( inx fld src fac unq slg ajx ) ) {
            my $src_file = "$table_path.$ext";
            my $dst_file = "$ramdisk_path.$ext";
            $_copy_atomic->( $src_file, $dst_file );
        }
    }

    return 1;
}

# ============================================================================
# Tier 4 (Async Write-Behind) Sync Event Tracking & Background Daemon Engine
# ============================================================================

# Returns absolute path to the sync events journal slot.
# ------------------------------------------------
sub ramdisk_sync_db_path {
    my ($self) = @_;
    return $self->journal_slot("sync_ramdisk");
}

# Returns the canonical Tier 4 sync daemon PID/lock file under lock_dir.
# ------------------------------------------------
sub ramdisk_daemon_pid_file {
    my ($self) = @_;
    return $self->get_path( 'lock', { type => 'ram', make => 1 } ) . '/amberdb_daemon.pid';
}

my %_LAST_DAEMON_CHECK;

# Ensures the Tier 4 background sync daemon is running using a ~0.05ms flock probe.
# Only spawns amberdb_daemon.pl when the daemon lock is NOT held.
# ------------------------------------------------
sub ramdisk_ensure_daemon {
    my ( $self, %opts ) = @_;

    my $pid_file = $self->ramdisk_daemon_pid_file();
    my $now      = time();
    if ( !$opts{force} && ( $now - ( $_LAST_DAEMON_CHECK{$pid_file} // 0 ) ) < 5 ) {
        return 1;
    }
    $_LAST_DAEMON_CHECK{$pid_file} = $now;

    require AmberDB::Base::OS;
    return 1 if AmberDB::Base::OS::os_is_pid_locked($pid_file);

    my $script = $opts{daemon_script};
    my $lib_dir;
    if ( !$script && defined $INC{'AmberDB.pm'} ) {
        require File::Basename;
        $lib_dir = File::Basename::dirname( $INC{'AmberDB.pm'} );
        my $cand = File::Spec->catfile( File::Basename::dirname($lib_dir), 'bin', 'amberdb_daemon.pl' );
        $script  = $cand if -e $cand;
    }
    return 0 unless defined $script && length $script && -e $script;

    my @cmd = (
        $^X,
        ( defined $lib_dir && -d $lib_dir ? ( '-I' . $lib_dir ) : () ),
        $script,
        'run',
        '--dbase_dir', $self->path('dbase_dir'),
        '--interval',  ( $opts{interval} // 1 ),
    );
    if ( $self->ramdisk_is_mounted() ) {
        my $rdir = $self->path('ramdisk_dir');
        push @cmd, ( '--ramdisk_dir', $rdir ) if defined $rdir && length $rdir;
    }

    my $devnull = File::Spec->devnull();
    open my $in_fh,  '<', $devnull;
    open my $out_fh, '>', $devnull;
    my $pid = AmberDB::Base::OS::os_spawn_process(
        \@cmd,
        stdin  => $in_fh,
        stdout => $out_fh,
        stderr => $out_fh,
    );
    close $in_fh  if $in_fh;
    close $out_fh if $out_fh;

    return $pid;
}

# Marks a record dirty in the RAM-disk sync events journal.
# Formats entry as: [ 'recs', $tableid, $file_path, $rid, $action, $pos, $raw, time() ]
# Appends to $journal_dir/sync_ramdisk
# ------------------------------------------------
sub ramdisk_mark_dirty {
    my ( $self, $file_path, $rid, $action, $raw, $pos ) = @_;

    return unless defined $file_path && length $file_path;
    return unless defined $rid && length $rid;
    $action //= 'edit';

    return unless $self->ramdisk_is_mounted();

    my $db_ext = $self->{db_ext} // 'db';
    my ($fname) = $file_path =~ m{([^/\\:]+)$};
    $fname =~ s{\.\Q$db_ext\E$}{} if defined $fname;
    my $tableid = $fname // 'default';

    my $norm_action = ( $action eq '1' || $action eq 'add' || $action eq 'insert' ) ? 'add'
                    : ( $action eq '2' || $action eq 'edit' || $action eq 'modify' || $action eq 'update' ) ? 'edit'
                    : ( $action eq '3' || $action eq 'del' || $action eq 'delete' ) ? 'del'
                    : $action;

    # If raw payload not supplied and not a delete, fetch from RAM-disk
    if ( !defined $raw && $norm_action ne 'del' ) {
        my $ram_path = $tableid ? $self->ramdisk_path($tableid) : undef;
        my $ram_file = $ram_path ? "$ram_path.$db_ext" : undef;
        if ( $ram_file && -e $ram_file ) {
            my $rec_hash = $self->recs_get( $ram_file, $rid );
            $raw = $rec_hash ? $rec_hash->{$rid} : undef;
        }
    }

    $self->journal_append( 'sync_ramdisk', [ 'recs', $tableid, $file_path, $rid, $norm_action, $pos // '', $raw, time() ] );
    if ( $self->config('ramdisk_auto_daemon') && !$ENV{AMBERDB_TEST_RAMDISK} ) {
        eval { $self->ramdisk_ensure_daemon() };
    }
    return 1;
}

# Removes dirty tracking marker for given record (used on immediate dual-write / txn commit).
# In the journal write-behind architecture, transactional writes bypass ramdisk_mark_dirty
# entirely via immediate dual-write. Retained as a harmless compatibility helper.
# ------------------------------------------------
sub ramdisk_unmark_dirty {
    my ( $self, $file_path, $rid ) = @_;
    return 1;
}

# Synchronizes pending dirty events from journal (sync_ramdisk) to persistent disk.
# If $target_table is specified, syncs only events matching that table.
# Atomically rotates active journal file: sync_ramdisk -> sync_ramdisk_${epoch}
# Processes all pending rotated journals, applies coalescing, and removes processed files.
# Returns number of synced events.
# ------------------------------------------------
sub ramdisk_sync {
    my ( $self, $target_table ) = @_;

    return 0 unless $self->ramdisk_is_mounted();

    # 1. Rotate active sync_ramdisk journal under lock
    $self->journal_rotate('sync_ramdisk');

    # 2. Scan for rotated journal files
    my @journal_files = $self->journal_scan('sync_ramdisk_');
    return 0 unless @journal_files;

    my $db_ext       = $self->{db_ext} // 'db';
    my $synced_count = 0;

    foreach my $jfile (@journal_files) {
        my @entries = $self->journal_read($jfile);
        next unless @entries;

        my ( @to_process, @to_keep );
        if ( defined $target_table && length $target_table ) {
            for my $e (@entries) {
                if ( ( $e->{tableid} // '' ) eq $target_table ) {
                    push @to_process, $e;
                }
                else {
                    push @to_keep, $e;
                }
            }
        }
        else {
            @to_process = @entries;
        }

        # If partial sync with target_table, re-queue events for other tables
        if (@to_keep) {
            my @re_entries = map {
                [ $_->{type}, $_->{tableid}, $_->{file_path}, $_->{key}, $_->{action}, $_->{pos}, $_->{payload}, $_->{epoch} ]
            } @to_keep;
            $self->journal_append( 'sync_ramdisk', @re_entries );
        }

        # 3. In-batch state machine coalescing
        # (add + edit) => add
        # (add + del)  => canceled (never touches persistent disk)
        # (edit + edit)=> edit
        # (edit + del) => del
        # (del + add)  => edit
        my %coalesced;
        my @ordered_keys;

        foreach my $entry (@to_process) {
            my $file_path = $entry->{file_path};
            my $rid       = $entry->{key};
            my $composite = "$file_path\0$rid";
            my $action    = $entry->{action};

            if ( !exists $coalesced{$composite} ) {
                push @ordered_keys, $composite;
                $coalesced{$composite} = {
                    entry  => $entry,
                    action => $action,
                    raw    => $entry->{payload},
                };
            }
            else {
                my $state      = $coalesced{$composite};
                my $old_action = $state->{action};

                if ( $old_action eq 'add' || $old_action eq '1' ) {
                    if ( $action eq 'edit' || $action eq '2' ) {
                        $state->{action} = 'add';
                        $state->{raw}    = $entry->{payload} if defined $entry->{payload};
                        $state->{entry}  = $entry;
                    }
                    elsif ( $action eq 'del' || $action eq '3' ) {
                        delete $coalesced{$composite};
                        @ordered_keys = grep { $_ ne $composite } @ordered_keys;
                    }
                }
                elsif ( $old_action eq 'edit' || $old_action eq '2' ) {
                    if ( $action eq 'edit' || $action eq '2' ) {
                        $state->{action} = 'edit';
                        $state->{raw}    = $entry->{payload} if defined $entry->{payload};
                        $state->{entry}  = $entry;
                    }
                    elsif ( $action eq 'del' || $action eq '3' ) {
                        $state->{action} = 'del';
                        $state->{raw}    = undef;
                        $state->{entry}  = $entry;
                    }
                }
                elsif ( $old_action eq 'del' || $old_action eq '3' ) {
                    if ( $action eq 'add' || $action eq '1' ) {
                        $state->{action} = 'edit';
                        $state->{raw}    = $entry->{payload} if defined $entry->{payload};
                        $state->{entry}  = $entry;
                    }
                }
            }
        }

        # 4. Flush coalesced events to persistent disk
        foreach my $composite (@ordered_keys) {
            my $state = $coalesced{$composite};
            next unless $state;

            my $entry      = $state->{entry};
            my $action     = $state->{action};
            my $raw        = $state->{raw};
            my $file_path  = $entry->{file_path};
            my $rid        = $entry->{key};
            my $tableid    = $entry->{tableid};
            my $table_info = $self->table_info($tableid);
            my $table_path = $self->table_path($tableid);
            my $ramdisk_path = $self->ramdisk_path($tableid);

            # If raw not present in journal payload, fetch from RAM-disk
            if ( !defined $raw && ( $action eq 'add' || $action eq 'edit' || $action eq '1' || $action eq '2' ) ) {
                my $ram_file = "$ramdisk_path.$db_ext";
                my $rec_hash = -e $ram_file ? $self->recs_get( $ram_file, $rid ) : undef;
                $raw = $rec_hash ? $rec_hash->{$rid} : undef;
            }

            if ( $action eq 'add' || $action eq 'edit' || $action eq '1' || $action eq '2' ) {
                if ( defined $raw ) {
                    # 1. Sync to persistent disk .db
                    if ( $self->table_write($file_path) ) {
                        $self->recs_put( $file_path, [ $rid, $raw ] );
                        $self->table_close($file_path);
                    }

                    # 2. Sync secondary index files on persistent disk
                    unless ( $self->config('use_simple') || ( $table_info && $table_info->{use_simple} ) ) {
                        my @decoded = ( $rid, $self->db_decode($raw) );
                        my @batch   = ( \@decoded );

                        # Base stream indexes
                        $self->records_add( $table_path, $table_info, $tableid, [$rid] );
                        $self->search_add( $table_path, $table_info, $tableid, \@batch );
                        $self->match_add( $table_path, $table_info, \@batch );
                        $self->sort_add( $table_path, $table_info, \@batch );
                        $self->unique_add( $table_path, $table_info, \@batch );
                        $self->slug_add( $table_path, $table_info, $tableid, \@batch ) if $table_info->{slug_block};

                        if ( $table_info->{use_junk} ) {
                            if ( $action eq 'add' || $action eq '1' ) {
                                my $is_junk = $self->junk_rules( $table_info, @decoded );
                                my $tier    = $is_junk ? 'B' : 'A';
                                $self->records_add( $table_path, $table_info, $tableid, [$rid], $tier );
                                $self->search_add( $table_path, $table_info, $tableid, \@batch, $tier );
                                $self->match_add( $table_path, $table_info, \@batch, $tier );
                                $self->sort_add( $table_path, $table_info, \@batch, $tier ) if $table_info->{sort_block};
                                $self->facet_add( $table_path, $table_info, \@batch ) if !$is_junk && $table_info->{use_facet};
                            }
                            else {
                                my @mod_pairs = ( [ $rid, [$rid], \@decoded ] );
                                $self->junk_transition( $table_path, $table_info, $tableid, \@mod_pairs );
                            }
                        }
                        else {
                            if ( $action eq 'add' || $action eq '1' ) {
                                $self->facet_add( $table_path, $table_info, \@batch ) if $table_info->{use_facet};
                            }
                            else {
                                my @mod_pairs = ( [ $rid, [$rid], \@decoded ] );
                                $self->facet_modify( $table_path, $table_info, \@mod_pairs ) if $table_info->{use_facet};
                            }
                        }
                    }
                }
            }
            elsif ( $action eq 'del' || $action eq '3' ) {
                # 1. Delete from persistent disk .db
                if ( -e $file_path && $self->table_write($file_path) ) {
                    $self->recs_del( $file_path, $rid );
                    $self->table_close($file_path);
                }

                # 2. Delete from secondary indexes on persistent disk
                unless ( $self->config('use_simple') || ( $table_info && $table_info->{use_simple} ) ) {
                    $self->records_del( $table_path, $table_info, [$rid], $tableid );
                    $self->search_del( $table_path, $table_info, $tableid, [ [$rid] ] );
                    $self->match_del( $table_path, $table_info, [ [$rid] ] );
                    $self->sort_del( $table_path, $table_info, [ [$rid] ] ) if $table_info->{sort_block};
                    $self->unique_del( $table_path, $table_info, [ [$rid] ] );
                    $self->slug_del( $table_path, $table_info, $tableid, [ [$rid] ] ) if $table_info->{slug_block};

                    if ( $table_info->{use_junk} ) {
                        $self->records_del( $table_path, $table_info, [$rid], $tableid, ['A', 'B'] );
                        $self->search_del( $table_path, $table_info, $tableid, [ [$rid] ], ['A', 'B'] );
                        $self->match_del( $table_path, $table_info, [ [$rid] ], ['A', 'B'] );
                        $self->sort_del( $table_path, $table_info, [ [$rid] ], ['A', 'B'] ) if $table_info->{sort_block};
                        $self->facet_del( $table_path, $table_info, [ [$rid] ] ) if $table_info->{use_facet};
                    }
                    else {
                        $self->facet_del( $table_path, $table_info, [ [$rid] ] ) if $table_info->{use_facet};
                    }
                }
            }

            $synced_count++;
        }

        # 5. Clean up processed rotated journal file and its lock
        $self->journal_delete($jfile);
    }

    return $synced_count;
}

# Flushes all pending dirty events across all tables to persistent disk.
# ------------------------------------------------
sub ramdisk_sync_all {
    my ($self) = @_;
    return $self->ramdisk_sync();
}

# ============================================================================
# Shared Memory (shmem) Operations - Pure RAM-Disk Key-Value Store
# Strictly active only when RAM-disk is mounted (zero fallback to disk)
# ============================================================================

sub set_shmem {
    my ( $self, $key, $val, $ttl ) = @_;
    return unless defined $key && length $key;
    return unless $self->ramdisk_is_mounted();

    my $shm_dir = $self->path('shmem_dir');
    return unless defined $shm_dir && -d $shm_dir;

    $key =~ s{[^a-zA-Z0-9_.-]}{_}g;
    my $file = "$shm_dir/$key.shm";

    my $payload = {
        expire => ( defined $ttl && $ttl > 0 ) ? ( time + $ttl ) : 0,
        data   => $val,
    };

    my $raw = $self->db_encode($payload);
    return unless defined $raw;

    my $old_umask = umask(0000);
    if ( open my $fh, '>:raw', $file ) {
        flock( $fh, 2 );    # LOCK_EX
        print $fh $raw;
        close $fh;
        chmod 0666, $file;
    }
    umask($old_umask);
    return 1;
}

sub get_shmem {
    my ( $self, $key ) = @_;
    return unless defined $key && length $key;
    return unless $self->ramdisk_is_mounted();

    my $shm_dir = $self->path('shmem_dir');
    return unless defined $shm_dir && -d $shm_dir;

    $key =~ s{[^a-zA-Z0-9_.-]}{_}g;
    my $file = "$shm_dir/$key.shm";
    return unless -e $file;

    my $raw;
    if ( open my $fh, '<:raw', $file ) {
        flock( $fh, 1 );    # LOCK_SH
        local $/;
        $raw = <$fh>;
        close $fh;
    }
    return unless defined $raw && length $raw;

    my $payload = $self->db_decode($raw);
    return unless ref($payload) eq 'HASH';

    if ( $payload->{expire} && $payload->{expire} < time ) {
        unlink $file;
        return;
    }

    return $payload->{data};
}

sub del_shmem {
    my ( $self, $key ) = @_;
    return 0 unless defined $key && length $key;
    return 0 unless $self->ramdisk_is_mounted();

    my $shm_dir = $self->path('shmem_dir');
    return 0 unless defined $shm_dir && -d $shm_dir;

    $key =~ s{[^a-zA-Z0-9_.-]}{_}g;
    my $file = "$shm_dir/$key.shm";
    return unlink $file if -e $file;
    return 0;
}

# Automatically invalidates/truncates child volatile RAM-disk tables
# when their parent_table receives writes or deletes.
# ------------------------------------------------
sub invalidate_child_ramdisk_tables {
    my ( $self, $parent_table ) = @_;
    return unless $parent_table;

    my %children;

    # 1. Check loaded schemas in memory
    if ( $self->{_table} && ref( $self->{_table} ) eq 'HASH' ) {
        for my $tbl ( keys %{ $self->{_table} } ) {
            my $info = $self->{_table}{$tbl};
            if ( $info && ( $info->{parent_table} // '' ) eq $parent_table && ( $info->{use_ramdisk} // 0 ) == 3 ) {
                $children{$tbl} = 1;
            }
        }
    }

    # 2. Check schema directory for any *.table with parent_table
    my $schema_dir = $self->path('schema_dir');
    if ( $schema_dir && -d $schema_dir ) {
        if ( opendir( my $dh, $schema_dir ) ) {
            while ( my $file = readdir($dh) ) {
                next unless $file =~ /^([a-zA-Z0-9_]+)\.table$/;
                my $tbl = $1;
                next if $tbl eq $parent_table;
                next if exists $children{$tbl};
                my $info = $self->table_info($tbl);
                if ( $info && ( $info->{parent_table} // '' ) eq $parent_table && ( $info->{use_ramdisk} // 0 ) == 3 ) {
                    $children{$tbl} = 1;
                }
            }
            closedir($dh);
        }
    }

    for my $child_table ( keys %children ) {
        $self->table_truncate($child_table);
    }
    return scalar keys %children;
}

1;

__END__

=head1 NAME

AmberDB::Base::Ramdisk - Transparent Physical RAM-Disk Acceleration Engine for AmberDB

=head1 SYNOPSIS

  use AmberDB;

  # 1. Global RAM-Disk Configuration (Canonical words: none, index, dual, temp, async)
  my $adb = AmberDB->new(
      cfg  => { use_ramdisk => "index" },
      path => { dbase_dir   => "/var/data/amberdb" }
  );

  # Or change dynamically at runtime:
  $adb->config(use_ramdisk => "dual");

  # 2. Per-Table Configuration & Overrides
  $adb->table_attr("catalog_category", use_ramdisk => "dual");  # Tier 2 (Full Mirror)
  $adb->table_attr("user_cart",        use_ramdisk => "async"); # Tier 4 (Write-Behind)
  $adb->table_attr("audit_archive",    use_ramdisk => "none");  # Tier 0 (Disk only)

  # 3. Synchronize Tier 4 Dirty Events to Disk (e.g. background daemon)
  my $synced = $adb->ramdisk_sync_all();

  # 4. Standard Transparent Operations (No special methods needed)
  my @item = $adb->read_id("catalog_category", 12);
  $adb->insert_id("catalog_category", 0, @category_data);
  $adb->modify_id("catalog_category", 12, @updated_data);

=head1 DESCRIPTION

C<AmberDB::Base::Ramdisk> provides transparent physical RAM-disk acceleration for AmberDB tables and indexes. It orchestrates filesystem-level memory mirroring (Linux C<tmpfs>, macOS C<APFS RAM-Disk> via C<hdiutil>, or Windows C<ImDisk>) without requiring manual cache management.

All RAM-disk operations run automatically in the background and are controlled via the C<use_ramdisk> option using integer levels or canonical names:

=over 4

=item * B<Tier 0 (none / off / 0):> Standard persistent disk access.

=item * B<Tier 1 (index / 1):> Secondary index files (C<.inx>, C<.src>, C<.fld>, C<.fac>, C<.unq>, C<.slg>) are maintained in RAM-disk while master data (C<.db>) remains on persistent disk.

=item * B<Tier 2 (dual / full / 2):> Master data (C<.db>) and all index files are mirrored on RAM-disk. Reads run directly from memory at microsecond speeds; writes synchronously dual-write to both RAM-disk and persistent disk.

=item * B<Tier 3 (temp / ram_only / 3):> Transient simple key-value store with zero persistent disk files and sliding TTL expiration (C<ramdisk_ttl>). Configured strictly per-table.

=item * B<Tier 4 (async / delay / 4):> High-throughput write-behind tier. All reads and writes occur exclusively in RAM-disk. Writes register dirty events in C<sync_ramdisk> journal with automatic event coalescing. A single-writer background daemon flushes changes to persistent disk. During active transactions (C<transact_start>), Tier 4 automatically elevates to synchronous Dual-Write to guarantee strict durability and immediate rollback.

=back

Developers interact with accelerated tables using only standard AmberDB methods (C<read_id>, C<search_table>, C<insert_id>, C<modify_id>, C<delete_id>, etc.).

=cut
