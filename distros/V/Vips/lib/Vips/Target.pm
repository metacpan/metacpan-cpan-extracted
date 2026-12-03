package Vips::Target;

use strict;
use warnings;
use IO::Handle ();
use Vips;

our $VERSION = '1.00';
our @ISA = ('Vips::Object');

require XSLoader;
XSLoader::load(__PACKAGE__, $VERSION);

sub new_to_callbacks {
    my ($class, %callbacks) = @_;
    Vips::_check_callbacks('new_to_callbacks', \%callbacks, write => qw(end read seek));
    return $class->_new_custom(@callbacks{qw(write end read seek)});
}

sub new_to_handle {
    my ($class, $fh) = @_;
    return $class->new_to_callbacks(
        Vips::_handle_callbacks('new_to_handle', $fh, 'print'),
        write => sub {
            return print({$fh} $_[0]) ? length $_[0] : -1;
        },
        end => sub {
            $fh->flush or die "flush failed: $!\n";
        },
    );
}

1;

__END__

=head1 NAME

Vips::Target - output for write_to_target of Vips::Image

=head1 SYNOPSIS

    my $target = Vips::Target->new_to_file('out.png');
    my $target = Vips::Target->new_to_descriptor($fh);   # real fd
    my $target = Vips::Target->new_to_handle($fh);       # any Perl handle
    my $target = Vips::Target->new_to_memory;
    my $target = Vips::Target->new_to_callbacks(
        write => sub { my ($bytes) = @_; ...; return length $bytes },
        end   => sub { ... },      # optional, called once at the end
    );

    $image->write_to_target($target, '.png');
    my $bytes = $memory_target->blob;

=head1 CALLBACKS

C<write> receives a byte string and returns the number of bytes written
(undef means all of them, -1 an error). C<end> is called when the image has
been written; its return value is ignored. C<read> and C<seek> are optional
and only needed by a few formats (e.g. TIFF); they work as in
L<Vips::Source>. An exception in a callback becomes a libvips error.

new_to_handle() does not close the handle, it only flushes it at the end.

=cut
