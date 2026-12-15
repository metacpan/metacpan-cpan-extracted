package AmberDB::Base;

use 5.016;
use warnings;
use Encode qw(is_utf8 encode decode);
use Carp qw(croak cluck);
use File::Spec;
use Fcntl qw(:DEFAULT :flock);
use AmberDB::Base::OS;
use parent qw(AmberDB::Locale AmberDB::Array);

our $VERSION = '5.26.7';
my $CREATED  = '2014-12-20';

# ------------------------------------------------
sub new {
    my $class = shift;
    my %args  = ( ref $_[0] eq 'HASH' ) ? %{ $_[0] } : @_;

    # Initialise the Language engine with the supplied language tag.
    # SUPER::new is AmberDB::Locale::new — it handles locale loading.
    my $self = $class->SUPER::new(%args);
    return $self;
}

# ============================================================================
# STRING UTILITIES (Trim & Whitespace Normalization)
# ============================================================================

# $adb->trim_space($string, [$flatten])
# Strips leading/trailing whitespace and normalizes internal spaces/newlines.
# ---------------------------------------------------------------------
sub trim_space {
    my ( $self, $string, $flatten ) = @_;

    return '' unless defined $string && length $string;

    $string =~ s/ / /g;
    $string =~ s/^\s+//;
    $string =~ s/\s+$//;
    $string =~ s/\r\n/\n/g;

    if ($flatten) {
        $string =~ s/[\r\n\t\s]+/ /g;
        $string =~ s/ *([,;]) */$1/g;
        $string =~ s/^\s+//;
        $string =~ s/\s+$//;
    }
    else {
        $string =~ s/\n/\\n/g;
        $string =~ s/\t/\\t/g;
        $string =~ s/\s+/ /g;
        $string =~ s/ *([,;]) */$1/g;
        $string =~ s/ *\\n */\n/g;
        $string =~ s/ *\\t */\t/g;
    }

    return $string;
}

# $data = $adb->set_charset($from, $to, $data);
# Converts between character encoding tables...
# ------------------------------------------------
sub set_charset {
    my ( $self, $from, $to, $data ) = @_;

    ( $from && $to && $data ) or return;

    return $data if ( $to eq "utf8" && utf8::is_utf8($data) );
    return encode( $to, decode( $from, $data ) );
}

# Extracts search words from string...
# my %words = $self->get_words($string);
# my %words = $self->get_words($string, $write, $table);
# ------------------------------------------------
sub get_words {
    my ( $self, $string, $action, $table ) = @_;

    $string or return;

    if ( ref($string) eq 'ARRAY' ) {
        $string = join " ", @$string;
    }

    my $is_write = ( $action && ( $action eq "write" || $action eq "1" ) ) ? 1 : 0;
    my $tbl_key  = defined $table ? "$table" : '';
    my $cache    = ( $self->{_cache} ||= {} );

    # 1. Tam ifade (string) bazinda cache kontrolu (orn: "George Orwell", "2015")
    my $gws_bucket = ( $cache->{gws}{"$is_write:$tbl_key"} ||= {} );
    if ( my $cached_words = $gws_bucket->{$string} ) {
        return wantarray ? %$cached_words : $cached_words;
    }

    # 2. Kelimeleri split et
    my @tokens = split /\s+/, $string;
    return () unless @tokens;

    # Tablo bazli min_char ve stop_word meta bilgisini 1 kez hazirla/cachele
    my $meta;
    if ( $tbl_key ne '' ) {
        $meta = $cache->{gw_meta}{$tbl_key};
        if ( !$meta ) {
            my $table_info = $self->table_info($table);
            my %jump;
            if ( $table_info && $table_info->{stop_word} ) {
                my $stop_word = lc( $self->trim_space( $self->to_ascii( $table_info->{stop_word} ) ) );
                %jump = map { $_ => 1 } split /\s+/, $stop_word;
            }
            my $minchar = ( $table_info && $table_info->{min_char} ) ? $table_info->{min_char} : 2;
            $meta = $cache->{gw_meta}{$tbl_key} = { minchar => $minchar, jump => \%jump, has_jump => scalar(keys %jump) ? 1 : 0 };
        }
    }
    else {
        $meta = { minchar => 2, jump => {}, has_jump => 0 };
    }

    my $minchar  = $meta->{minchar};
    my $jump     = $meta->{jump};
    my $has_jump = $meta->{has_jump};
    my $gw_cache = ( $cache->{gw} ||= {} );
    my $prules   = $self->{_phonetic_rules};

    my %words;
    foreach my $str (@tokens) {
        next unless length $str;

        # 3. Kelime bazinda cache kontrolu
        my $str_val = $gw_cache->{$str};

        if ( !defined $str_val ) {
            if ( $minchar && length($str) < $minchar ) {
                $gw_cache->{$str} = '';
                next;
            }

            if ( $str =~ /\A[a-zA-Z0-9]+\z/ ) {
                $str_val = CORE::lc($str);
                if ($prules) {
                    foreach my $rule (@$prules) {
                        my ( $re, $sub ) = @$rule;
                        $str_val =~ s/$re/$sub/g;
                    }
                }
                if ( $minchar && length($str_val) < $minchar ) {
                    $gw_cache->{$str} = '';
                    next;
                }
                $gw_cache->{$str} = $str_val;
            }
            else {
                $str_val = $self->normalize_word( $str, $is_write );

                my @sub;
                foreach my $w ( split /\s+/, $str_val ) {
                    next unless length $w;
                    if ( $minchar && length($w) < $minchar ) {
                        $gw_cache->{$w} = '';
                        next;
                    }
                    push @sub, $w;
                }
                $str_val = join( " ", @sub );
                $gw_cache->{$str} = $str_val;
            }
        }

        next unless length $str_val;

        if ( index($str_val, ' ') >= 0 ) {
            foreach my $w ( split /\s+/, $str_val ) {
                next unless length $w;
                if ( $has_jump && $jump->{$w} ) {
                    $gw_cache->{$w} = '';
                    $gw_cache->{$str} = '' if $str eq $w;
                    next;
                }
                $words{$w} = $w;
            }
        }
        else {
            if ( $has_jump && $jump->{$str_val} ) {
                $gw_cache->{$str_val} = '';
                $gw_cache->{$str} = '' if $str eq $str_val;
                next;
            }
            $words{$str_val} = $str_val;
        }
    }

    # Tam ifadeyi sinirli (<= 50K kayit, <= 256 byte) olarak cachele
    if ( length($string) <= 256 && scalar(keys %$gws_bucket) < 50_000 ) {
        $gws_bucket->{$string} = \%words;
    }

    return wantarray ? %words : \%words;
}

# ============================================================================


# ============================================================================
# FILESYSTEM DIRECTORY UTILITIES
# ============================================================================

# $bool = $adb->dir_exist($dir);
# Checks if a directory, alias, symbolic link, or filesystem entry exists.
# ------------------------------------------------
sub dir_exist {
    my ( $self, $dir ) = @_;

    return 0 unless defined $dir && length $dir;
    return ( -d $dir || -l $dir || -e $dir ) ? 1 : 0;
}

# my @files = $adb->dir_files($dir, [$pattern], [%opts]);
# ------------------------------------------------
sub dir_files {
    my ( $self, $dir, $pattern, %opts ) = @_;

    return () unless defined $dir && length($dir) && -d $dir;

    my $full_path  = $opts{full_path}  // 1;
    my $files_only = $opts{files_only} // 1;
    my $do_sort    = $opts{sort}       // 1;

    my $regex;
    if ( defined $pattern && length($pattern) ) {
        if ( ref($pattern) eq 'Regexp' ) {
            $regex = $pattern;
        }
        else {
            my $p = $pattern;
            $p = quotemeta($p);
            $p =~ s/\\\*/.*/g;
            $p =~ s/\\\?/./g;
            $regex = qr/^$p$/;
        }
    }

    opendir my $dh, $dir or return ();
    my @entries = grep { $_ ne '.' && $_ ne '..' } readdir($dh);
    closedir $dh;

    my @results;
    foreach my $entry (@entries) {
        if ( $regex ) {
            next unless $entry =~ $regex;
        }

        my $path = File::Spec->catfile( $dir, $entry );
        if ( $files_only ) {
            next unless -f $path;
        }

        push @results, $full_path ? $path : $entry;
    }

    return $do_sort ? sort { $a cmp $b } @results : @results;
}

# ============================================================================
# RECORD SORTING BY ID (Fallback utility)
# ============================================================================

# @liste = $self->db_sortid("_", @liste);       # if no table
# @liste = $self->db_sortid("table_id", @liste);
# ------------------------------------------------
sub db_sortid {
    my ( $self, $table, @records ) = @_;

    scalar @records or return ();

    my $is_simple = $self->config('use_simple') || ( $table && $self->table_attr( $table, 'use_simple' ) );
    my $field     = ( ref( $records[0] ) eq "ARRAY" ) ? 0 : undef;
    my $sort_type = $is_simple ? 'ascii' : 'num';

    return $self->array_sort( $sort_type, 'desc', $field, @records );
}

# ============================================================================
# PATHS AND CONFIGURATION
# ============================================================================

# $self->set_datadir("/path/to/dbase")
# ------------------------------------------------
sub _resolve_full_path {
    my ( $self, $path ) = @_;

    return '.' if !defined $path || $path eq '' || $path eq '.';

    $path =~ s{(?<=[^:/\\])[/\\]+$}{};
    return '.' if $path eq '.';

    if ( File::Spec->file_name_is_absolute($path) && $path !~ m{(?:^|[/\\])\.\.?(?:[/\\]|$)} ) {
        return $path;
    }

    my $abs    = File::Spec->file_name_is_absolute($path) ? $path : File::Spec->rel2abs($path);
    my $sep    = ( AmberDB::Base::OS::os_is_win32() && $abs =~ m{\\} && $abs !~ m{/} ) ? '\\' : '/';
    my $prefix = '';
    if ( $abs =~ s{^([A-Za-z]:[/\\]?)}{} ) {
        $prefix = $1;
        $prefix .= $sep unless $prefix =~ m{[/\\]$};
    }
    elsif ( $abs =~ s{^(//[^/]+/[^/]+/?)}{} ) {
        $prefix = $1;
        $prefix .= '/' unless $prefix =~ m{/$};
    }
    elsif ( $abs =~ s{^[/\\]+}{} ) {
        $prefix = $sep;
    }

    my @parts;
    for my $seg ( split m{[/\\]+}, $abs ) {
        next if $seg eq '' || $seg eq '.';
        if ( $seg eq '..' ) {
            pop @parts if @parts;
        }
        else {
            push @parts, $seg;
        }
    }
    return $prefix . join( $sep, @parts );
}

sub set_datadir {
    my ( $self, $dbase_dir ) = @_;

    $dbase_dir or return;
    $dbase_dir = $self->_resolve_full_path($dbase_dir);

    # declarations (persistent storage only; ramdisk directories are dynamically provisioned on mount)
    my @dirs = qw(
      dbase_dir table_dir schema_dir backup_dir
      buffer_dir journal_dir lock_dir session_dir config_dir
    );
    foreach my $dir (@dirs) {
        $self->{_path}->{$dir} //= "";
    }

    $self->{_path}->{dbase_dir} = $dbase_dir;

    # db_ext tanımlı ve "db" değil ise simple moduna al
    my $db_ext = $self->config('db_ext');
    if ( length($db_ext) && $db_ext ne "db" ) {
        $self->config( use_simple => 1 );
    }

    # do not proceed if simple mode
    if ( $self->config('use_simple') ) {
        $self->{_path}->{backup_dir}  = $dbase_dir;
        $self->{_path}->{buffer_dir}  = $dbase_dir;
        $self->{_path}->{journal_dir} = $dbase_dir;
        $self->{_path}->{schema_dir}  = $dbase_dir;
        $self->{_path}->{table_dir}   = $dbase_dir;
        $self->{_path}->{lock_dir}    = "$dbase_dir/lock";
        $self->{_path}->{session_dir} = "$dbase_dir/session";
        $self->{_path}->{config_dir}  = "$dbase_dir/config";
        return 1;
    }

    $self->{_path}->{journal_dir} = "$dbase_dir/journal";
    $self->{_path}->{backup_dir}  = "$dbase_dir/backup";
    $self->{_path}->{buffer_dir}  = "$dbase_dir/buffer";
    $self->{_path}->{schema_dir}  = "$dbase_dir/schema";
    $self->{_path}->{table_dir}   = "$dbase_dir/table";
    $self->{_path}->{lock_dir}    = "$dbase_dir/lock";
    $self->{_path}->{session_dir} = "$dbase_dir/session";
    $self->{_path}->{config_dir}  = "$dbase_dir/config";

    # Auto-load connect.pl if present in datadir
    if ( -f "$dbase_dir/config/connect.pl" ) {
        my $cfg = $self->_load_connect_config();
        if ( $cfg && ref($cfg) eq 'HASH' && $cfg->{database} ) {
            $self->{_connect}->{database} = $cfg->{database};
        }
    }

    unless ( $self->config('test') || $self->config('no_mkdir') || $^C ) {
        if ( defined $dbase_dir && $dbase_dir ne "." && $dbase_dir ne "" ) {
            for my $dir (
                $self->{_path}->{dbase_dir},
                $self->{_path}->{table_dir},
                $self->{_path}->{schema_dir},
                $self->{_path}->{backup_dir},
                $self->{_path}->{buffer_dir},
                $self->{_path}->{journal_dir},
                $self->{_path}->{lock_dir},
                $self->{_path}->{session_dir},
            ) {
                if ( defined $dir && length($dir) && !$self->dir_exist($dir) ) {
                    $self->make_path($dir);
                }
            }
        }
    }

    $self->ramdisk_setup() unless $^C || $self->config('no_mkdir');
    return 1;
}

# Utility method to create a directory path.
# ------------------------------------------------
sub make_path {
    my ( $self, $path ) = @_;
    return 1 if $^C;
    unless ( -d $path ) {
        require File::Path;
        File::Path::make_path($path);
    }
    return 1;
}

# my $cfg_val = $adb->config("language");
# ------------------------------------------------
sub config {
    my ( $self, @args ) = @_;

    # 1. No arguments: return shallow copy of all configuration
    if ( !@args ) {
        return { %{ $self->{_cfg} || {} } };
    }

    # 2. Single scalar argument: getter -> $adb->config('language')
    if ( @args == 1 && !ref( $args[0] ) ) {
        my $key = $args[0];
        if ( $key eq 'user' ) {
            return $self->{_connect}->{username} // $self->{_cfg}->{user} // 'user_system';
        }
        if ( $key eq 'simple' || $key eq 'use_simple' ) {
            return $self->{_cfg}->{use_simple} // '';
        }
        return $self->{_cfg}->{ $key } // '';
    }

    # 3. Setter: key-value list or hashref
    my %pairs = ( @args == 1 && ref( $args[0] ) eq 'HASH' ) ? %{ $args[0] } : @args;

    my $hooks = {
        language => sub {
            my $val = shift;
            $self->{_cfg}->{language} = $val;
            $self->_load_locale($val);
        },
        db_ext => sub {
            my $val = shift;
            $self->{_cfg}->{db_ext} = $val;
            $self->{db_ext} = $val;
            if ( defined $val && $val ne "db" ) {
                $self->{_cfg}->{use_simple} = 1;
            }
            $self->_invalidate_table_paths();
        },
        use_simple => sub {
            my $val = shift;
            $self->{_cfg}->{use_simple} = $val ? 1 : 0;
            $self->_invalidate_table_paths();
        },
        simple => sub {
            my $val = shift;
            $self->{_cfg}->{use_simple} = $val ? 1 : 0;
            $self->_invalidate_table_paths();
        },
        use_ramdisk => sub {
            my $val = shift;
            my $tier = $self->normalize_ramdisk_tier($val);
            if ( $tier == 3 ) {
                $tier = 0;
            }
            $self->{_cfg}->{use_ramdisk} = $tier;
            $self->_invalidate_table_paths();
        },
    };

    while ( my ( $key, $val ) = each %pairs ) {
        if ( exists $hooks->{$key} ) {
            $hooks->{$key}->($val);
        }
        else {
            $self->{_cfg}->{$key} = $val;
            if ( $key eq 'user' ) {
                $self->{_connect}->{username} = $val;
            }
        }
    }

    return $self;
}

# my $dbase_dir = $adb->path("dbase_dir");         # getter
# $adb->path({ backup_dir => "$tmpdir/backup" });  # setter
# $adb->path( custom_path => "/opt/data" );        # setter
# ------------------------------------------------
sub path {
    my ( $self, @args ) = @_;

    # 1. No arguments: return shallow copy of all path mappings
    if ( !@args ) {
        return { %{ $self->{_path} || {} } };
    }

    # 2. Single scalar argument: getter -> $adb->path('dbase_dir')
    if ( @args == 1 && !ref( $args[0] ) ) {
        return $self->{_path}->{ $args[0] } // '';
    }

    # 3. Setter: key-value list or hashref
    my %pairs = ( @args == 1 && ref( $args[0] ) eq 'HASH' ) ? %{ $args[0] } : @args;

    for my $key ( keys %pairs ) {
        $self->{_path}->{$key} = $pairs{$key};
    }
    $self->_invalidate_table_paths();

    return $self;
}

# my $path = $adb->get_path($sub, \%opts);
# my $path = AmberDB->get_path($sub, { type => 'disk'|'ram', dbase_dir => ... });
# Authoritative path resolver for persistent storage ('disk') or RAM-disk ('ram',
# with automatic fallback to 'disk' when RAM-disk is unmounted). Safe as both
# an instance method and a side-effect-free pre-new() class method.
# ------------------------------------------------
sub get_path {
    my ( $self, @args ) = @_;

    my ( $sub, $opts );
    if ( @args == 1 && ref( $args[0] ) eq 'HASH' ) {
        $sub  = '';
        $opts = $args[0];
    }
    else {
        $sub  = shift @args // '';
        $opts = ( @args && ref( $args[0] ) eq 'HASH' ) ? $args[0] : ( @args ? {@args} : {} );
    }

    my $type = lc( $opts->{type} // 'disk' );
    if ( $type ne 'disk' && $type ne 'ram' ) {
        croak "[AMBERDB_PATH_ERROR] Invalid get_path type '$type' (expected 'disk' or 'ram')";
    }

    if ( defined $sub && length $sub ) {
        if ( $sub !~ /\A[A-Za-z0-9_-]+\z/ ) {
            croak "[AMBERDB_PATH_ERROR] Invalid directory name '$sub' in get_path (single ASCII [A-Za-z0-9_-] name required)";
        }
    }
    else {
        $sub = '';
    }

    my $db = $opts->{database}
      // ( ref( $opts->{connect} ) eq 'HASH' ? $opts->{connect}{database} : undef );
    if ( defined $db && length $db ) {
        if ( $db !~ /\A[A-Za-z0-9_]+\z/ ) {
            croak "[AMBERDB_PATH_ERROR] Invalid database id '$db' (only ASCII [A-Za-z0-9_] allowed)";
        }
    }

    my $explicit_dir = $opts->{dbase_dir}
      // ( ref( $opts->{path} ) eq 'HASH' ? $opts->{path}{dbase_dir} : undef );
    my $has_explicit = defined $explicit_dir && length $explicit_dir;

    my $dbase_dir;
    if ($has_explicit) {
        $dbase_dir = AmberDB::Base->_resolve_full_path($explicit_dir);
    }
    elsif ( ref($self) ) {
        $dbase_dir = $self->path('dbase_dir');
        $dbase_dir = AmberDB::Base->_resolve_full_path('.')
          unless defined $dbase_dir && length $dbase_dir;
    }
    else {
        $dbase_dir = ( defined $db && length $db )
          ? AmberDB::Base->_resolve_full_path("./.amberdb_$db")
          : AmberDB::Base->_resolve_full_path('.');
    }

    my $base;
    if ( $type eq 'disk' ) {
        $base = $dbase_dir;
    }
    else {
        my $has_ram_override = ( defined $opts->{ramdisk_base} && length $opts->{ramdisk_base} )
          || ( defined $opts->{ramdisk_dir} && length $opts->{ramdisk_dir} );
        if ( ref($self) && !$has_explicit && !$has_ram_override ) {
            $base = $self->path('ramdisk_dir') if $self->ramdisk_is_mounted();
        }
        else {
            require AmberDB::Base::Ramdisk;
            $base = AmberDB::Base::Ramdisk->_ramdisk_dir_readonly( $dbase_dir, $opts );
        }
        $base = $dbase_dir unless defined $base && length $base;
    }

    $base =~ s{(?<=[^:/])[/\\]+$}{} unless $base eq '.';
    my $result = length($sub) ? "$base/$sub" : $base;

    if ( $opts->{make} && !$^C && !-d $result ) {
        require File::Path;
        File::Path::make_path($result);
    }

    return $result;
}

# Invalidate cached table paths if global path-affecting configurations change
# ------------------------------------------------
sub _invalidate_table_paths {
    my ($self) = @_;

    if ( $self->{_table} && ref( $self->{_table} ) eq 'HASH' ) {
        for my $tbl ( keys %{ $self->{_table} } ) {
            delete $self->{_table}->{$tbl}->{_path}
              if ref( $self->{_table}->{$tbl} ) eq 'HASH';
        }
    }
}

# ============================================================================
# AUTHENTICATION & PASSWORD CRYPTOGRAPHY (Salted SHA-256)
# my ($count, @records) = $adb->recs_cutting($offset, $limit, @records);
# ------------------------------------------------
sub recs_cutting {
    my ( $self, $offset, $limit, @records ) = @_;

    $offset ||= 0;
    $limit  ||= 0;
    $offset = 0 if $offset < 0;
    my $count = scalar @records;
    return ( $count, @records ) unless $limit;

    my $end = ( $offset + $limit ) > $count ? $count : ( $offset + $limit );
    @records = @records[ $offset .. ( $end - 1 ) ];

    return ( $count, @records );
}

# Minimal date helper without external dependencies.
# Populates $self->{date}: year, day_id, minute_id, second_id, str
# ------------------------------------------------
sub init_date {
    my ($self) = @_;

    if ( $self->can('get_date') ) {
        $self->{date} = $self->get_date();
    }
    else {
        my ( $sec, $min, $hour, $mday, $mon, $year ) = localtime(time);
        $year += 1900;
        $mon  += 1;

        my $month = sprintf "%02d", $mon;
        my $day   = sprintf "%02d", $mday;
        my $hr    = sprintf "%02d", $hour;
        my $mn    = sprintf "%02d", $min;
        my $sc    = sprintf "%02d", $sec;

        $self->{date} = {
            year      => $year,
            day_id    => "${year}${month}${day}",
            minute_id => "${year}${month}${day}${hr}${mn}",
            second_id => "${year}${month}${day}${hr}${mn}${sc}",
            str       => "${day}/${month}/${year} - ${hr}:${mn}:${sc}",
        };
    }

    return $self->{date};
}

1;
