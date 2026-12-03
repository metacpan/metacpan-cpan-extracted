package Vips;

use strict;
use warnings;

our $VERSION;
BEGIN {
    $VERSION = '1.00';
    require XSLoader;
    XSLoader::load(__PACKAGE__, $VERSION);    # vips_init() and the callback lock
}

use Vips::Error;
use Vips::Operation;

# File suffixes libvips can save to ('.jpg', '.png', ...), sorted, each once.
sub get_suffixes {
    my %seen;
    return sort grep { !$seen{$_}++ } _get_suffixes();
}

# Private helpers shared by Vips::Source and Vips::Target.

# Check a callback list: $required must be a code ref, nothing unknown.
sub _check_callbacks {
    my ($method, $callbacks, $required, @optional) = @_;
    Vips::Error->throw("$method: '$required' callback is required")
        unless ref $callbacks->{$required} eq 'CODE';
    my %known = map { $_ => 1 } $required, @optional;
    my @unknown = sort grep { !$known{$_} } keys %$callbacks;
    Vips::Error->throw("$method: unknown callbacks: @unknown") if @unknown;
    return;
}

# read / seek callbacks on a Perl filehandle ($can: method an IO::Handle-like
# object must have).
sub _handle_callbacks {
    my ($method, $fh, $can) = @_;
    Vips::Error->throw("$method: not a filehandle")
        unless defined fileno($fh) || ref $fh eq 'GLOB' || eval { $fh->can($can) };
    binmode $fh;
    return (
        read => sub {
            my $n = read($fh, my $buffer, $_[0]);
            return defined $n ? $buffer : undef;
        },
        seek => sub {
            my ($offset, $whence) = @_;
            return seek($fh, $offset, $whence) ? tell($fh) : -1;
        },
    );
}

package Vips::Object;

# Base class of Vips::Image, Vips::Source and Vips::Target.
# DESTROY (g_object_unref) is in lib/Vips.xs. Objects wrap GObject pointers
# owned by one interpreter: a new ithread gets undef instead of a copy, which
# would unref the same object twice.
sub CLONE_SKIP { 1 }

1;

__END__

=head1 NAME

Vips - Perl binding for libvips

=head1 SYNOPSIS

    use Vips::Image;

    my ($major, $minor, $micro) = Vips::version();
    print Vips::version_string(), "\n";
    my @suffixes = Vips::get_suffixes();  # formats libvips can write: .jpg, .png ...
    if (Vips::at_least(8, 15)) { ... }     # libvips version check

    Vips::cache_set_max(100);            # operations
    Vips::cache_set_max_mem(50 << 20);   # bytes
    Vips::cache_set_max_files(10);
    Vips::concurrency_set(4);
    Vips::leak_set(1);                   # report leaked objects at exit

    # For untrusted input (uploads etc.): disable loaders and savers that
    # are not designed for hostile files (ImageMagick, matload, vipsload...).
    Vips::block_untrusted_set(1);
    # Block one operation class and its subclasses, e.g. all PDF loading.
    Vips::operation_block_set('VipsForeignLoadPdf', 1);

With libvips 8.15.1 or later a blocked loader is skipped when the format is
detected: the next loader that can read the data is used instead, or loading
fails. Earlier libvips finds the blocked loader and loading fails with an
"operation is blocked" error, so blocked files are rejected either way.

See L<Vips::Image>, L<Vips::Operations>, L<Vips::Source>, L<Vips::Target>,
L<Vips::Const>, L<Vips::Error>.

=head1 AUTHOR

Sergey Panteleev

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Sergey Panteleev.

This library is free software, released under the MIT License;
see the F<LICENSE> file.

=cut
