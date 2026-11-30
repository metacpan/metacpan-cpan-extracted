package RmlUi::Renderer;

use strict;
use warnings;

our $VERSION = '0.02';

1;

__END__

=head1 NAME

RmlUi::Renderer - Contract for application-provided RmlUi rendering backends

=head1 SYNOPSIS

    use RmlUi;
    RmlUi::initialize(renderer => $backend);
    my $context = RmlUi::create_context('main', 800, 600);
    # Load documents and update the context.
    # The application manages frame setup and presentation.
    $context->render;
    RmlUi::shutdown();

=head1 DESCRIPTION

A backend is any Perl object implementing the required methods below.
It need not inherit from this package. It is retained until shutdown.
All calls are synchronous on the owning interpreter and thread.
The application is responsible for creating a graphics device, selecting
the render target before render, and presenting frames afterwards.

Resource IDs are positive opaque integers allocated by the binding.
Zero means no resource. Store backend resources by their supplied ID,
not by a native pointer. Data is copied into Perl-owned values.

=head1 REQUIRED METHODS

=head2 compile_geometry($id, $vertices, $indices)

Create geometry associated with the ID, returning true on success.
Vertices are array references of eight numbers:
C<[x, y, red, green, blue, alpha, u, v]>. RGBA components are 0..255,
premultiplied alpha. Indices are zero-based triangle indices.

=head2 render_geometry($id, $x, $y, $texture_id)

Draw compiled triangles with the given translation in pixels and
texture ID (zero for untextured geometry). Return value ignored.

=head2 release_geometry($id)

Release the corresponding geometry. Return value ignored.

=head2 load_texture($id, $source)

Load an image from the supplied resource path. Return an array
reference C<[$width, $height]> on success or undef on failure.
Texture colors should be premultiplied alpha.

=head2 generate_texture($id, $rgba, $width, $height)

Create a texture from a byte string of premultiplied RGBA pixels
(four bytes per pixel). Return true on success.

=head2 release_texture($id)

Release the corresponding texture.

=head2 enable_scissor_region($enabled)

Enable or disable clipping to the scissor rectangle.

=head2 set_scissor_region($x, $y, $width, $height)

Set the scissor rectangle in context coordinates.

=head1 OPTIONAL METHODS

=head2 set_transform($matrix)

Receive undef for the identity transform or an array reference of
16 matrix coefficients in row-major order. Apply transforms in
accordance with the RmlUi rendering contract. A backend without this
method does not support transformed elements.

=head2 enable_clip_mask($enabled), render_to_clip_mask($operation, $id, $x, $y)

Implement both for geometry-based clipping. Operations are 0 (set),
1 (set inverse), and 2 (intersect). The clip mask affects all geometry
and layer compositing. Scissor clipping remains independent.

=head2 push_layer($id), composite_layers($source, $destination, $blend, $filters), pop_layer($id)

Implement all three together for offscreen rendering. Push creates
and activates a transparent layer within the current scissor region,
returning true on success. Zero is the base layer. Composite applies
the array of compiled filter IDs, then blends into the destination;
blend is 0 (normal alpha blend) or 1 (replace). Source and destination
may coincide. Pop releases the specified top layer and restores the
previous render target. A successful push always receives its pop,
even if a later callback fails.

=head2 save_layer_as_texture($id)

Copy the current layer into a texture using the current scissor bounds.
Return true on success. The texture is later released with
C<release_texture>. Requires layer methods.

=head2 save_layer_as_mask_image($id)

Save the current layer as a filter mask using the current scissor
bounds. Return true on success. The mask is released with
C<release_filter>. Requires layer and filter methods.

=head2 compile_filter($id, $name, $parameters), release_filter($id)

Implement both (and layer methods) for filters such as blur,
brightness and drop-shadow. Compile returns true on success; return
false for unsupported filters.

=head2 compile_shader($id, $name, $parameters), render_shader($shader, $geometry, $x, $y, $texture), release_shader($id)

Implement all three for gradients and custom shaders. Compile returns
true on success; return false for unsupported shaders.

Filter and shader parameters are copied hashes. Numeric and string
variants become scalars; vectors are array references of 2, 3 or 4
components; colors are RGBA arrays (0..255 for byte colors, 0..1 for
float colors). Gradient C<color_stop_list> is an array of hashes with
C<color> (premultiplied byte RGBA), C<position> (numeric value), and
C<unit> (native RmlUi Unit enum). Unknown or pointer variants become undef.

=head1 LIFETIME AND ERRORS

Return false (or undef for load_texture) if resource creation fails.
The backend must clean up any partial allocation before returning
failure or throwing. Only successfully created resources receive
release callbacks. Release methods should not throw.

Callback exceptions are caught and rethrown after the enclosing native
operation finishes. Other drawing/creation callbacks are skipped after
the first error in that operation, but resource releases, successful
layer pops and clipping/transform resets still run.
A failed frame should not be presented. Explicit shutdown releases
resources while the backend is still retained; destroy the graphics
device afterwards. END-time shutdown also releases resources but
cannot propagate renderer errors.

Do not call into RmlUi from renderer callbacks. Perform any DOM or
context changes before or after the enclosing native call.

=head1 LIMITATIONS

This exposes the basic and advanced RmlUi 6.3 rendering callbacks.
The backend itself must implement the graphics operations. Perl arrays
prioritize portability and clarity over maximum rendering throughput;
native or packed-buffer backends may be added separately.

=cut
