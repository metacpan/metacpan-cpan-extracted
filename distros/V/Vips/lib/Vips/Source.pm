package Vips::Source;

use strict;
use warnings;
use Vips;

our $VERSION = '1.00';
our @ISA = ('Vips::Object');

require XSLoader;
XSLoader::load(__PACKAGE__, $VERSION);

sub new_from_callbacks {
    my ($class, %callbacks) = @_;
    Vips::_check_callbacks('new_from_callbacks', \%callbacks, read => 'seek');
    return $class->_new_custom(@callbacks{qw(read seek)});
}

sub new_from_handle {
    my ($class, $fh) = @_;
    return $class->new_from_callbacks(Vips::_handle_callbacks('new_from_handle', $fh, 'read'));
}

1;

__END__

=head1 NAME

Vips::Source - input for Vips::Image->new_from_source

=head1 SYNOPSIS

    my $source = Vips::Source->new_from_file('input.jpg');
    my $source = Vips::Source->new_from_memory($bytes);
    my $source = Vips::Source->new_from_descriptor($fh);   # real fd
    my $source = Vips::Source->new_from_handle($fh);       # any Perl handle
    my $source = Vips::Source->new_from_target($memory_target);
    my $source = Vips::Source->new_from_callbacks(
        read => sub { my ($length) = @_; ...; return $bytes },  # '' at EOF
        seek => sub { my ($offset, $whence) = @_; ...; return $new_pos },
    );

    my $image = Vips::Image->new_from_source($source, '');

    $source->filename;      # file name (new_from_file), else undef
    $source->is_file;       # true for a file opened by name
    $source->is_mappable;   # true if the whole input is addressable in memory
                            # (a file or a memory area), not a stream

=head1 CALLBACKS

C<read> receives the maximum number of bytes and returns a string (empty at
end of file, undef on error). C<seek> is optional; it receives offset and
whence (0, 1, 2 as for C<seek>) and returns the new position, or -1 if the
stream can't seek. An exception in a callback becomes a libvips error.

libvips may call the callbacks from its worker threads while the Perl code
is inside a libvips call. Callbacks of all sources and targets are run one
at a time (one process-wide lock); don't call into Vips from a callback.

new_from_memory() does not copy the data (see L<Vips::Image/LOADING>).

=cut
