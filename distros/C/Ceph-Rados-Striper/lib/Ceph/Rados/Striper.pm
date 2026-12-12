package Ceph::Rados::Striper;

use 5.026001;
use strict;
use warnings;
use Carp;
use Ceph::Rados 0.24 ();
use overload ();
use Scalar::Util qw/blessed openhandle refaddr reftype/;

require Exporter;
use AutoLoader;

our @ISA = qw(Exporter);

our $VERSION = '0.13';

# Preloaded methods go here.

my $STRIPE_UNIT  = 64 * 1024;
my $STRIPE_COUNT = 5;
my $OBJECT_SIZE  = 120 * 1024 * 1024;
my $CHUNK_SIZE   = 1024 * 1024;

# each object's part of a call is sent as one OSD write
my $DEFAULT_OSD_MAX_WRITE = 90 * 1024 * 1024;

# per-striper state, keyed by refaddr
my (%LAYOUT_SET, %PID_OF, %ALIGN_OF);

sub new {
    my ($class, $io_context) = @_;
    my $obj = create($io_context);
    bless $obj, $class;
    $PID_OF{refaddr $obj} = $$;
    $ALIGN_OF{refaddr $obj} = $io_context->pool_required_alignment;
    return $obj;
}

sub object_layout {
    my ($self, $stripe_unit, $stripe_count, $object_size) = @_;
    $stripe_unit  //= $STRIPE_UNIT;
    $stripe_count //= $STRIPE_COUNT;
    $object_size  //= $OBJECT_SIZE;
    $LAYOUT_SET{refaddr $self} = 1;
    $self->_object_layout($stripe_unit, $stripe_count, $object_size);
}

sub _default_layout {
    my ($self) = @_;
    $self->object_layout unless $LAYOUT_SET{refaddr $self};
}

sub CLONE_SKIP { 1 }

sub DESTROY {
    my $self = shift;
    local ($., $@, $!, $^E, $?);
    delete $LAYOUT_SET{refaddr $self};
    delete $ALIGN_OF{refaddr $self};
    my $pid = delete $PID_OF{refaddr $self} // return;
    $self->destroy if $pid == $$;
}

sub write {
    my ($self, $soid, $source) = @_;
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
    my ($self, $soid, $data, $length, $offset) = @_;
    return $offset ? $self->_write($soid, $data, $length, $offset)
                   : $self->_write_full($soid, $data, $length);
}

# some pools only accept aligned appends
# https://docs.ceph.com/en/latest/rados/api/librados/#c.rados_ioctx_pool_required_alignment2
sub _aligned {
    my ($self, $size) = @_;
    my $align = $ALIGN_OF{refaddr $self} or return $size;
    return $align > $size ? $align : $size - $size % $align;
}

# converts $_[0] in place
sub _to_bytes {
    Carp::confess "Called with a reference as data"
        if ref \$_[0] eq 'GLOB' or ref $_[0] and !overload::Method($_[0], '""');
    $_[0] = "$_[0]" if ref $_[0];
    utf8::downgrade($_[0], 1)
        or Carp::confess "Wide character in data";
}

sub write_handle_perl {
    my ($self, $soid, $handle) = @_;
    Carp::confess "Called with not an open handle"
        unless openhandle $handle;
    $self->_default_layout;
    my ($retval, $data, $more, $eof);
    my $offset = 0;
    my $size = $self->_aligned($CHUNK_SIZE);
    until ($eof) {
        my $length = 0;
        # short reads misalign later chunks
        while ($length < $size) {
            # no OFFSET, some tied handles refuse it
            my $got = $length ? sysread($handle, $more, $size - $length)
                              : sysread($handle, $data, $size);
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
        $retval = $self->_write_chunk($soid, $data, $length, $offset)
            or last;
        $offset += $length;
    }
    $retval = $self->_write_chunk($soid, '', 0, 0) unless $offset;
    return $retval;
}

sub write_handle {
    my ($self, $soid, $handle, $debug) = @_;
    Carp::confess "Called with not an open handle"
        unless openhandle $handle;
    return &write_handle_perl if tied *$handle;
    $self->_default_layout;
    my $wrotelen = $self->_write_from_fh($soid, $handle, ~0, $debug, $self->_aligned($CHUNK_SIZE));
    return $wrotelen if $wrotelen;
    $self->_write_chunk($soid, '', 0, 0);
    return "0E0";
}

sub write_data {
    my ($self, $soid, $data) = @_;
    _to_bytes($data);
    my $length = length($data);
    $self->_default_layout;
    # zero-length write still creates object
    return $self->_write_chunk($soid, $data, 0, 0) unless $length;
    my $retval;
    my $size = $self->_aligned($CHUNK_SIZE);
    for (my $offset = 0; $offset < $length; $offset += $size) {
        my $chunk = $length - $offset;
        $chunk = $size if $chunk > $size;
        $retval = $self->_write_chunk($soid, substr($data, $offset, $chunk), $chunk, $offset)
            or last;
    }
    return $retval;
}

sub append {
    my ($self, $soid, $data) = @_;
    _to_bytes($data);
    my $length = length($data);
    return $self->_append($soid, $data, $length)
        if $length <= $DEFAULT_OSD_MAX_WRITE;
    my $retval;
    my $size = $self->_aligned($DEFAULT_OSD_MAX_WRITE);
    for (my $offset = 0; $offset < $length; $offset += $size) {
        my $chunk = $length - $offset;
        $chunk = $size if $chunk > $size;
        $retval = $self->_append($soid, substr($data, $offset, $chunk), $chunk)
            or last;
    }
    return $retval;
}

sub read_handle_perl {
    my ($self, $soid, $handle, $len, $off) = @_;
    my $is_filehandle = openhandle($handle);
    my $is_tied = $is_filehandle && tied *$handle;
    my $is_writable_object = (blessed($handle) && $handle->can('write'));
    Carp::confess "Called with neither an open filehandle equivalent nor an object with a \`write\` method"
        unless $is_filehandle or $is_writable_object;
    Carp::confess "Called with a closed handle"
        if !$is_filehandle and reftype($handle) =~ /^(?:GLOB|IO)\z/;
    $off //= 0;
    if (!$len) {
        my ($size) = $self->_stat($soid);
        $len = $size > $off ? $size - $off : 0;
    }
    my $count = 0;
    my $end = $len + $off;
    for (my $pos = $off; $pos < $end; $pos += $CHUNK_SIZE) {
        my $chunk = $end - $pos;
        $chunk = $CHUNK_SIZE if $chunk > $CHUNK_SIZE;
        my $data = $self->_read($soid, $chunk, $pos);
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
    my ($self, $soid, $handle, $len, $off, $debug) = @_;
    if (blessed($handle) and $handle->can('write')) {
        &read_handle_perl;
    } elsif (openhandle $handle) {
        return &read_handle_perl if tied *$handle;
        $self->_read_to_fh($soid, $handle, $len||0, $off||0, $debug||0);
    } else {
        Carp::confess "Called with neither an open filehandle equivalent nor an object with a \`write\` method";
    }
}

sub read {
    my ($self, $soid, $len, $off) = @_;
    # if undefined is passed as len, we stat the obj first to get the correct len
    if (!defined($len)) {
        ($len, undef) = $self->stat($soid);
    }
    $off ||= 0;
    $self->_read($soid, $len, $off);
}

sub stat {
    my ($self, $soid) = @_;
    $self->_stat($soid);
}

sub mtime {
    my ($self, $soid) = @_;
    my (undef, $mtime) = $self->stat($soid);
    $mtime;
}

sub size {
    my ($self, $soid) = @_;
    my ($size, undef) = $self->stat($soid);
    $size;
}

sub remove  {
    my ($self, $soid) = @_;
    $self->_default_layout;
    $self->_remove($soid);
}

# Items to export into callers namespace by default. Note: do not export
# names by default without a very good reason. Use EXPORT_OK instead.
# Do not simply export all your public functions/methods/constants.

# This allows declaration	use Ceph::Rados::Striper ':all';
# If you do not need this, moving things directly into @EXPORT or @EXPORT_OK
# will save memory.
our %EXPORT_TAGS = ( 'all' => [ qw(
	LIBRADOSSTRIPER_VERSION_CODE
	LIBRADOSSTRIPER_VER_EXTRA
	LIBRADOSSTRIPER_VER_MAJOR
	LIBRADOSSTRIPER_VER_MINOR
) ] );

our @EXPORT_OK = ( @{ $EXPORT_TAGS{'all'} } );

our @EXPORT = qw(
	LIBRADOSSTRIPER_VERSION_CODE
	LIBRADOSSTRIPER_VER_EXTRA
	LIBRADOSSTRIPER_VER_MAJOR
	LIBRADOSSTRIPER_VER_MINOR
);

sub AUTOLOAD {
    # This AUTOLOAD is used to 'autoload' constants from the constant()
    # XS function.

    my $constname;
    our $AUTOLOAD;
    ($constname = $AUTOLOAD) =~ s/.*:://;
    croak "&Ceph::Rados::Striper::constant not defined" if $constname eq 'constant';
    my ($error, $val) = constant($constname);
    if ($error) {
        croak $error unless @_ and eval { $_[0]->isa(__PACKAGE__) };
        croak sprintf q{Can't locate object method "%s" via package "%s"},
            $constname, ref $_[0] || $_[0];
    }
    {
	no strict 'refs';
	# Fixed between 5.005_53 and 5.005_61
#XXX	if ($] >= 5.00561) {
#XXX	    *$AUTOLOAD = sub () { $val };
#XXX	}
#XXX	else {
	    *$AUTOLOAD = sub { $val };
#XXX	}
    }
    goto &$AUTOLOAD;
}

require XSLoader;
XSLoader::load('Ceph::Rados::Striper', $VERSION);

# Preloaded methods go here.

# Autoload methods go after =cut, and are processed by the autosplit program.

1;
__END__
# Below is stub documentation for your module. You'd better edit it!

=head1 NAME

Ceph::Rados::Striper - Perl extension to wrap libradosstriper-dev and provide striping for L<Ceph::Rados>.

=head1 SYNOPSIS

  use Ceph::Rados;
  use Ceph::Rados::Striper;

  Ceph::Rados::Striper->new($ioctx);

=head1 DESCRIPTION

A mostly drop-in replacement for L<Ceph::Rados::IO> objects, which provides read/write/delete/stat methods

=head2 EXPORT

The constants below.

=head2 Exportable constants

  LIBRADOSSTRIPER_VERSION_CODE
  LIBRADOSSTRIPER_VER_EXTRA
  LIBRADOSSTRIPER_VER_MAJOR
  LIBRADOSSTRIPER_VER_MINOR

=head1 METHODS

=head2 object_layout(stripe_unit, stripe_count, object_size)

Sets the object layout.  Defaults are 64k, 5, and 120Mb.

Stripe unit is the smallest unit of data.  Files will be zero padded up to a multiple of this.

Stripe count is the number of stripes per object.

Object size is the threshold at which an extra set of stripes will be created.  i.e. for the defaults, a 121Mb file will have 10 stripes.

=head2 write(soid, source)

Wraps C<rados_striper_write_full()> and C<rados_striper_write()>.  Write data from the source, to a ceph object with the supplied ID, replacing any existing content.  Source can either be a perl scalar, or a handle to read data from.  Returns a true value on success (for a handle that is not tied, the number of bytes written).  Croaks on failure.

Data is written in chunks, so a failed write leaves the object incomplete.

=head2 write_data(soid, data)

=head2 write_handle(soid, handle)

As L<write_data()>, but explicitly declaring the source type.

=head2 append(soid, data)

Wraps C<rados_striper_append()>.  Appends data to the ceph object with the supplied ID.  Data must be a perl scalar, not a handle.  Returns 1 on success.  Croaks on failure.

=head2 stat(soid)

Wraps C<rados_striper_stat()>.  Returns a 2-element list of (filesize, mtime) for the ceph object with the supplied ID.

=head2 read(soid, len=filesize, offset=0)

Wraps C<rados_striper_read()>.  Read data from the ceph object with the supplied ID, and return the data read.  Croaks on failure.

=head2 read_handle(soid, handle, len=remaining, offset=0)

As C<read()>, but writes the data directly to the supplied handle instead of returning it.  If len == 0, read from offset to end.  Returns the number of bytes read.

The handle can also be an object with a C<write> method, which is called with each chunk and must die on failure; its return value is ignored.

=head2 destroy()

Wraps C<rados_striper_destroy()>.  Releases the underlying striper early.  Called automatically when the object goes out of scope.  Stripers croak if used after their cluster handle is shut down; release them first.

=head2 remove(soid)

Wraps C<rados_striper_remove()>.  Deletes the ceph object with the supplied ID.  Returns 1 on success.  Croaks on failure.

=head1 THREADS AND FORKS

Stripers are not cloned into new threads, and forked children do not release them on exit.  Each thread or child process should create its own.

=head1 SEE ALSO

libradosstriper-dev
L<Ceph::Rados>

=head1 AUTHOR

Alex Bowley, E<lt>alex@openimp.netE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2020 by Alex Bowley

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself, either Perl version 5.26.1 or,
at your option, any later version of Perl 5 you may have available.


=cut
