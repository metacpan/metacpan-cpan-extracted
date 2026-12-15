package AmberDB::Base::Journal;

use 5.016;
use warnings;
use Carp qw(cluck);
use Fcntl qw(:DEFAULT :flock);
use AmberDB::Base::OS ();

our $VERSION = '5.26.7';
my $CREATED  = '2026-12-12';

# ============================================================================
# JOURNAL PATH & SLOT RESOLUTION
# ============================================================================

sub journal_dir {
    my ($self) = @_;
    my $dir = $self->path('journal_dir')
           || ( ( $self->path('dbase_dir') || '.' ) . '/journal' );
    $dir =~ s{[\\/]+$}{};
    unless ( -d $dir ) {
        $self->make_path($dir);
    }
    return $dir;
}

sub journal_slot {
    my ( $self, $name ) = @_;
    $name //= 'journal';

    my $jdir = $self->journal_dir();

    my $prefix = '';
    if ( $self->config('use_section') ) {
        $prefix = ( $self->config('section') // 'center' ) . '-';
    }

    my $file_name = "${prefix}${name}";
    return wantarray ? ( $jdir, $file_name ) : "$jdir/$file_name";
}

sub _resolve_journal_path {
    my ( $self, $target ) = @_;
    return unless defined $target && length $target;
    return $target if $target =~ m{[/\\]};
    return $self->journal_slot($target);
}

# ============================================================================
# OS DURABILITY & LIVENESS DELEGATION (via AmberDB::Base::OS)
# ============================================================================

sub journal_is_pid_alive {
    my ( $self, $pid ) = @_;
    return AmberDB::Base::OS::os_is_pid_alive($pid);
}

# ============================================================================
# JOURNAL STREAMING I/O, ROTATION, COMPACTION & CLEANUP
# ============================================================================

sub _serialize_journal_line {
    my ( $self, $entry ) = @_;
    my $line = ( ref($entry) eq 'ARRAY' ) ? $self->journal_encode(@$entry) : "$entry";
    $line =~ s/\r?\n\z//;
    utf8::encode($line) if utf8::is_utf8($line);
    return $line;
}

sub journal_write_fh {
    my ( $self, $fh, $entry, %opts ) = @_;
    return 0 unless $fh && defined $entry;

    binmode($fh);
    my $line = $self->_serialize_journal_line($entry);

    print {$fh} "$line\n" or return 0;
    defined( $fh->flush() ) or return 0;
    if ( $opts{sync} ) {
        AmberDB::Base::OS::os_sync_handle($fh) or return 0;
    }
    return 1;
}

sub journal_append {
    my ( $self, $slot_or_path, @entries ) = @_;

    my $target_path = $self->_resolve_journal_path($slot_or_path);
    return unless defined $target_path && length $target_path;
    return unless @entries;

    my $lock_file = "${target_path}.lock";
    open my $lfh, '>>', $lock_file or do {
        cluck "[DB_JOURNAL] Cannot open lock file $lock_file: $!\n";
        return;
    };
    flock( $lfh, LOCK_EX );

    open my $fh, '>>', $target_path or do {
        flock( $lfh, LOCK_UN );
        close $lfh;
        cluck "[DB_JOURNAL] Cannot open $target_path for append: $!\n";
        return;
    };
    binmode($fh);

    my $sync = $self->config('journal_sync') ? 1 : 0;
    my $ok   = 1;
    for my $item (@entries) {
        my $line = $self->_serialize_journal_line($item);
        unless ( print {$fh} "$line\n" ) {
            $ok = 0;
            last;
        }
    }

    if ($ok) {
        defined( $fh->flush() ) or $ok = 0;
        if ( $ok && $sync ) {
            AmberDB::Base::OS::os_sync_handle($fh) or $ok = 0;
        }
    }
    close($fh) or $ok = 0;

    flock( $lfh, LOCK_UN );
    close $lfh;

    return $ok ? 1 : 0;
}

sub journal_scan_records {
    my ( $self, $slot_or_path, $cb ) = @_;
    return 0 unless ref($cb) eq 'CODE';

    my $target_path = $self->_resolve_journal_path($slot_or_path);
    return 0 unless defined $target_path && -e $target_path;

    my $lock_file = "${target_path}.lock";
    my $lfh;
    if ( -e $lock_file ) {
        open $lfh, '<', $lock_file;
        flock( $lfh, LOCK_SH ) if $lfh;
    }

    open my $fh, '<', $target_path or do {
        if ($lfh) { flock( $lfh, LOCK_UN ); close $lfh; }
        cluck "[DB_JOURNAL] Cannot open $target_path for read: $!\n";
        return 0;
    };
    binmode($fh);

    my $count = 0;
    while ( my $line = <$fh> ) {
        # Skip incomplete torn tail from an unclean crash
        next unless $line =~ /\n\z/;
        my $rec = $self->journal_decode($line);
        next unless $rec;
        $cb->($rec);
        $count++;
    }
    close $fh;

    if ($lfh) {
        flock( $lfh, LOCK_UN );
        close $lfh;
    }

    return $count;
}

sub journal_read {
    my ( $self, $slot_or_path ) = @_;
    my @records;
    $self->journal_scan_records( $slot_or_path, sub { push @records, $_[0] } );
    return @records;
}

sub journal_rotate {
    my ( $self, $slot_or_path, $epoch ) = @_;

    my $target_path = $self->_resolve_journal_path($slot_or_path);
    return unless defined $target_path && -e $target_path && -s $target_path;

    my $lock_file = "${target_path}.lock";
    open my $lfh, '>>', $lock_file or return;
    flock( $lfh, LOCK_EX );

    unless ( -e $target_path && -s $target_path ) {
        flock( $lfh, LOCK_UN );
        close $lfh;
        return;
    }

    $epoch //= time();
    my $base_rotated = "${target_path}_${epoch}";
    my $rotated_path = $base_rotated;
    my $counter      = 1;
    while ( -e $rotated_path ) {
        $rotated_path = "${base_rotated}_${counter}";
        $counter++;
    }

    my $ok = AmberDB::Base::OS::os_atomic_rename( $target_path, $rotated_path );
    if ($ok) {
        if ( my ($dir) = $rotated_path =~ m{\A(.*)[/\\]} ) {
            AmberDB::Base::OS::os_sync_dir($dir);
        }
    }

    flock( $lfh, LOCK_UN );
    close $lfh;

    return $ok ? $rotated_path : undef;
}

sub journal_compact {
    my ( $self, $slot_or_path, $writer_cb ) = @_;
    return 0 unless ref($writer_cb) eq 'CODE';

    my $target_path = $self->_resolve_journal_path($slot_or_path);
    return 0 unless defined $target_path && length $target_path;

    my $lock_file = "${target_path}.lock";
    open my $lfh, '>>', $lock_file or do {
        cluck "[DB_JOURNAL] Cannot open lock file $lock_file: $!\n";
        return 0;
    };
    flock( $lfh, LOCK_EX );

    my $tmp_file = "${target_path}.tmp.$$";
    open my $tfh, '>', $tmp_file or do {
        flock( $lfh, LOCK_UN );
        close $lfh;
        cluck "[DB_JOURNAL] Cannot open temp compact file $tmp_file: $!\n";
        return 0;
    };
    binmode($tfh);

    my $write_ok = 1;
    my $emit     = sub {
        my ($entry) = @_;
        $write_ok &&= $self->journal_write_fh( $tfh, $entry );
        return $write_ok;
    };

    my $cb_ok = eval { $writer_cb->($emit); 1 };
    if ( !$cb_ok || !$write_ok ) {
        close $tfh;
        unlink $tmp_file if -e $tmp_file;
        flock( $lfh, LOCK_UN );
        close $lfh;
        cluck "[DB_JOURNAL] Compact writer failed: " . ( $@ || $! || 'write error' ) . "\n";
        return 0;
    }

    my $sync_ok = AmberDB::Base::OS::os_sync_handle($tfh);
    my $cls_ok  = close($tfh);
    if ( ( !$sync_ok && !AmberDB::Base::OS::os_is_win32() ) || !$cls_ok ) {
        unlink $tmp_file if -e $tmp_file;
        flock( $lfh, LOCK_UN );
        close $lfh;
        return 0;
    }

    my $ren_ok = AmberDB::Base::OS::os_atomic_rename( $tmp_file, $target_path );
    if ( !$ren_ok ) {
        unlink $tmp_file if -e $tmp_file;
        flock( $lfh, LOCK_UN );
        close $lfh;
        return 0;
    }

    if ( my ($dir) = $target_path =~ m{\A(.*)[/\\]} ) {
        AmberDB::Base::OS::os_sync_dir($dir);
    }

    flock( $lfh, LOCK_UN );
    close $lfh;
    return 1;
}

sub journal_delete {
    my ( $self, $slot_or_path ) = @_;

    my $target_path = $self->_resolve_journal_path($slot_or_path);
    return unless defined $target_path;

    # Intentionally preserve .lock sidecar to avoid lock-inode races with concurrent writers
    if ( -e $target_path ) {
        unlink $target_path;
    }
    return 1;
}

sub journal_scan {
    my ( $self, $prefix ) = @_;
    $prefix //= 'sync_ramdisk_';

    my $jdir = $self->journal_dir();
    return () unless -d $jdir;

    my $sec_prefix = '';
    if ( $self->config('use_section') ) {
        $sec_prefix = ( $self->config('section') // 'center' ) . '-';
    }
    my $full_prefix = "${sec_prefix}${prefix}";

    opendir my $dh, $jdir or return ();
    my @found;
    while ( my $f = readdir($dh) ) {
        next if $f eq '.' || $f eq '..' || $f =~ /\.lock\z/ || $f =~ /\.tmp(?:\.\d+)?\z/;
        if ( index( $f, $full_prefix ) == 0 && $f =~ /_\d+(?:_\d+)?\z/ ) {
            push @found, "$jdir/$f";
        }
    }
    closedir $dh;

    return sort @found;
}

1;

__END__

=encoding utf8

=head1 NAME

AmberDB::Base::Journal - Authoritative Base64-TSV Journal Layer for AmberDB

=head1 DESCRIPTION

Centralizes journal path resolution, locked streaming append/scan/read, crash-tail
protection, atomic rotation and compaction, and orphan PID liveness checks for
L<AmberDB>, C<AmberDB::Base::Transact>, C<AmberDB::Base::Ramdisk>, and
C<AmberDB::Tools::Maintain> (Base64-TSV codecs C<journal_encode> and
C<journal_decode> live in L<AmberDB::Base::Encoder>).

=cut
