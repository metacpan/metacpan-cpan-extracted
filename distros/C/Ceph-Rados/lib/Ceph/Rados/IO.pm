package Ceph::Rados::IO;

use 5.014002;
use strict;
use warnings;
use Carp;
use overload ();
use Scalar::Util qw/blessed openhandle refaddr reftype/;

use Ceph::Rados::List;

# stupid, pointless version mandated by cpan
our $VERSION = '0.24';

our @ISA = qw();

my $CHUNK_SIZE = 1024 * 1024;

# Preloaded methods go here.

# TODO should query cluster for this value
my $DEFAULT_OSD_MAX_WRITE = 90 * 1024 * 1024;

my %PID_OF;

sub new {
    my ($class, $context, $pool_name) = @_;
    my $obj = create($context, $pool_name);
    bless $obj, $class;
    $PID_OF{refaddr $obj} = $$;
    return $obj;
}

sub list {
    my $self = shift;
    Ceph::Rados::List->new($self);
}

sub CLONE_SKIP { 1 }

sub DESTROY {
    my $self = shift;
    local ($., $@, $!, $^E, $?);
    my $pid = delete $PID_OF{refaddr $self} // return;
    $self->destroy if $pid == $$;
}

sub write {
    my ($self, $oid, $source) = @_;
    if (openhandle($source)) {
        &write_handle;
    } elsif (ref \$source eq 'GLOB' or ref $source and !overload::Method($source, '""')) {
        Carp::confess "Called with neither data nor an open handle";
    } else {
        &write_data;
    }
}

# first chunk truncates existing object
sub _write_chunk {
    my ($self, $oid, $data, $length, $offset) = @_;
    return $offset ? $self->_write($oid, $data, $length, $offset)
                   : $self->_write_full($oid, $data, $length);
}

# converts $_[0] in place
sub _to_bytes {
    Carp::confess "Called with a reference as data"
        if ref \$_[0] eq 'GLOB' or ref $_[0] and !overload::Method($_[0], '""');
    $_[0] = "$_[0]" if ref $_[0];
    utf8::downgrade($_[0], 1)
        or Carp::confess "Wide character in data";
}

# some pools only accept aligned appends
# https://docs.ceph.com/en/latest/rados/api/librados/#c.rados_ioctx_pool_required_alignment2
sub _aligned {
    my ($self, $size) = @_;
    my $align = $self->_pool_required_alignment or return $size;
    return $align > $size ? $align : $size - $size % $align;
}

sub write_handle_perl {
    my ($self, $oid, $handle) = @_;
    my ($retval, $data, $more, $eof);
    my $offset = 0;
    my $size = $self->_aligned($DEFAULT_OSD_MAX_WRITE);
    until ($eof) {
        my $length = 0;
        # short reads misalign later chunks
        while ($length < $size) {
            # no OFFSET, some tied handles refuse it
            my $want = $size - $length;
            $want = $CHUNK_SIZE if $length and $want > $CHUNK_SIZE;
            my $got = $length ? sysread($handle, $more, $want)
                              : sysread($handle, $data, $want);
            unless (defined $got) {
                next if $!{EINTR};
                Carp::confess "Could not read from filehandle: $!";
            }
            unless ($got) {
                $eof = 1;
                last;
            }
            $data .= $more if $length;
            $length += $got;
        }
        last unless $length;
        #printf "Writing bytes %i to %i\n", $offset, $offset+$length;
        $retval = $self->_write_chunk($oid, $data, $length, $offset)
            or last;
        # add returned length to offset, not read length - they shouldn't differ, but this is probably safer
        $offset += $length;
    }
    $retval = $self->_write_chunk($oid, '', 0, 0) unless $offset;
    return $retval;
}

sub write_handle {
    my ($self, $oid, $handle) = @_;
    Carp::confess "Called with not an open handle"
        unless openhandle $handle;
    return &write_handle_perl if tied *$handle;
    my $wrote = $self->_write_from_fh($oid, $handle, ~0, 0, $self->_aligned($CHUNK_SIZE));
    return $wrote if $wrote;
    $self->_write_chunk($oid, '', 0, 0);
    return "0E0";
}

sub write_data {
    my ($self, $oid, $data) = @_;
    _to_bytes($data);
    my $length = length($data);
    # single rados_write_full replaces the object atomically
    # https://docs.ceph.com/en/latest/rados/api/librados/#c.rados_write_full
    return $self->_write_full($oid, $data, $length)
        if $length <= $DEFAULT_OSD_MAX_WRITE;
    my $retval;
    my $size = $self->_aligned($CHUNK_SIZE);
    for (my $offset = 0; $offset < $length; $offset += $size) {
        my $chunk = $length - $offset;
        $chunk = $size if $chunk > $size;
        #printf "Writing bytes %i to %i\n", $offset, $offset+$chunk;
        $retval = $self->_write_chunk($oid, substr($data, $offset, $chunk), $chunk, $offset)
            or last;
    }
    return $retval;
}

sub append {
    my ($self, $oid, $data) = @_;
    _to_bytes($data);
    my $length = length($data);
    return $self->_append($oid, $data, $length)
        if $length <= $DEFAULT_OSD_MAX_WRITE;
    my $max = $self->_aligned($DEFAULT_OSD_MAX_WRITE);
    my $retval;
    for (my $offset = 0; $offset < $length; $offset += $max) {
        my $chunk = substr($data, $offset, $max);
        $retval = $self->_append($oid, $chunk, length $chunk)
            or last;
    }
    return $retval;
}

sub read_handle_perl {
    my ($self, $oid, $handle, $len, $off) = @_;
    my $is_filehandle = openhandle($handle);
    my $is_tied = $is_filehandle && tied *$handle;
    my $is_writable_object = (blessed($handle) && $handle->can('write'));
    Carp::confess "Called with neither an open filehandle equivalent nor an object with a \`write\` method"
        unless $is_filehandle or $is_writable_object;
    Carp::confess "Called with a closed handle"
        if !$is_filehandle and reftype($handle) =~ /^(?:GLOB|IO)\z/;
    $off //= 0;
    if (!$len) {
        my ($size) = $self->_stat($oid);
        $len = $size > $off ? $size - $off : 0;
    }
    my $count = 0;
    my $end = $len + $off;
    for (my $pos = $off; $pos < $end; $pos += $DEFAULT_OSD_MAX_WRITE) {
        my $chunk = $end - $pos;
        $chunk = $DEFAULT_OSD_MAX_WRITE if $chunk > $DEFAULT_OSD_MAX_WRITE;
        my $data = $self->_read($oid, $chunk, $pos);
        last unless length $data;
        if ($is_tied) {
            local ($\, $,);
            print {$handle} $data
                or Carp::confess "Could not write to filehandle: $!";
        } elsif ($is_filehandle) {
            my $wrote = syswrite $handle, $data;
            Carp::confess "Could not write to filehandle: $!"
                unless defined $wrote and $wrote == length $data;
        } else {
            $handle->write($data)
        }
        $count += length $data;
    }
    return $count;
}

sub read_handle {
    my ($self, $oid, $handle, $len, $off) = @_;
    if (blessed($handle) and $handle->can('write')) {
        &read_handle_perl;
    } elsif (openhandle $handle) {
        return &read_handle_perl if tied *$handle;
        $self->_read_to_fh($oid, $handle, $len||0, $off||0);
    } else {
        Carp::confess "Called with neither an open filehandle equivalent nor an object with a \`write\` method";
    }
}


sub read {
    my ($self, $oid, $len, $off) = @_;
    # if undefined is passed as len, we stat the obj first to get the correct len
    if (!defined($len)) {
        ($len, undef) = $self->stat($oid);
    }
    $off ||= 0;
    $self->_read($oid, $len, $off);
}

sub stat {
    my ($self, $oid) = @_;
    $self->_stat($oid);
}

sub pool_required_alignment {
    my ($self) = @_;
    return $self->_pool_required_alignment();
}

sub mtime {
    my ($self, $oid) = @_;
    my (undef, $mtime) = $self->stat($oid);
    $mtime;
}

sub size {
    my ($self, $oid) = @_;
    my ($size, undef) = $self->stat($oid);
    $size;
}

# Autoload methods go after =cut, and are processed by the autosplit program.

1;
__END__
# Below is stub documentation for your module. You'd better edit it!

=head1 NAME

Ceph::Rados::IO - Perl wrapper to librados IO context.

=head1 METHODS

=head2 list()

Wraps C<rados_objects_list_open()>.  Returns a list context for the pool, as a L<Ceph::Rados::List> object.

=head2 write(oid, source)

Wraps C<rados_write_full()> and C<rados_write()>.  Write data from the source, to a ceph object with the supplied ID, replacing any existing content.  Source can either be a perl scalar, or a handle to read data from.  Returns a true value on success (for a handle that is not tied, the number of bytes written).  Croaks on failure.

A scalar of up to 90MiB is replaced in one atomic operation.  Larger scalars and handles are written in chunks, so a failed write leaves the object incomplete.  90MiB is the default C<osd_max_write_size>; a cluster with a lower limit rejects larger scalars.

=head2 write_data(oid, data)

=head2 write_handle(oid, handle)

As L<write_data()>, but explicitly declaring the source type.

=head2 append(oid, data)

Wraps C<rados_append()>.  Appends data to the ceph object with the supplied ID.  Data must be a perl scalar, not a handle.  Returns 1 on success.  Croaks on failure.

=head2 stat(oid)

Wraps C<rados_stat()>.  Returns a 2-element list of (filesize, mtime) for the ceph object with the supplied ID.

=head2 read(oid, len=filesize, offset=0)

Wraps C<rados_read()>.  Read data from the ceph object with the supplied ID, and return the data read.  A len of 0 returns an empty string.  Croaks on failure.

=head2 read_handle(oid, handle, len=remaining, offset=0)

As C<read()>, but writes the data directly to the supplied handle instead of returning it.  If len == 0, read from offset to end.  Returns the number of bytes read.

The handle can also be an object with a C<write> method, which is called with each chunk and must die on failure; its return value is ignored.

=head2 destroy()

Wraps C<rados_ioctx_destroy()>.  Releases the IO context early.  Called automatically when the object goes out of scope.

=head2 remove(oid)

Wraps C<rados_remove()>.  Deletes the ceph object with the supplied ID.  Returns 1 on success.  Croaks on failure.

=cut
