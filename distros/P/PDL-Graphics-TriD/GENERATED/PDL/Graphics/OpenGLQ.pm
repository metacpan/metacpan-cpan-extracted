#
# GENERATED WITH PDL::PP from lib/PDL/Graphics/OpenGLQ.pd! Don't modify!
#
package PDL::Graphics::OpenGLQ;

our @EXPORT_OK = qw(gl_sphere gl_font_texture gen_arrowheads triangle_normals );
our %EXPORT_TAGS = (Func=>\@EXPORT_OK);

use PDL::Core;
use PDL::Exporter;
use DynaLoader;


   
   our @ISA = ( 'PDL::Exporter','DynaLoader' );
   push @PDL::Core::PP, __PACKAGE__;
   bootstrap PDL::Graphics::OpenGLQ ;








#line 11 "lib/PDL/Graphics/OpenGLQ.pd"

=head1 NAME

PDL::Graphics::OpenGLQ - quick routines to plot lots of stuff from ndarrays.

=head1 SYNOPSIS

only for internal use - see source

=head1 DESCRIPTION

only for internal use - see source

=head1 AUTHOR

Copyright (C) 1997,1998 Tuomas J. Lukka.
All rights reserved. There is no warranty. You are allowed
to redistribute this software / documentation under certain
conditions. For details, see the file COPYING in the PDL
distribution. If this file is separated from the PDL distribution,
the copyright notice should be included in the file.

=cut
#line 51 "lib/PDL/Graphics/OpenGLQ.pm"


=head1 FUNCTIONS

=cut






=head2 gl_sphere

=for sig

 Signature: (
    [o] vertices(tri=3,nVert=CALC(calc_nVert($COMP(slices),$COMP(stacks))));
    [o] normals(tri,nVert);
    uint [o] stripIdx(nidx=CALC(calc_numIdxs($COMP(slices),$COMP(stacks))));; float radius; int slices; int stacks)
 Types: (float)

=for usage

 ($vertices, $normals, $stripIdx) = gl_sphere($radius, $slices, $stacks);
 gl_sphere($vertices, $normals, $stripIdx, $radius, $slices, $stacks);    # all arguments given

=for ref

info not available

=pod

Broadcasts over its inputs.

=for bad

C<gl_sphere> does not process bad values.
It will set the bad-value flag of all output ndarrays if the flag is set for any of the input ndarrays.

=cut




*gl_sphere = \&PDL::gl_sphere;






=head2 gl_font_texture

=for sig

 Signature: ([o] texture(width=CALC(pdl_3d_bitmapFontWidth()),height=CALC(pdl_3d_bitmapHeight()));
    int [o] rightbound(c=CALC(pdl_3d_bitmapFontQuantity())); float [o] orig(o=2))
 Types: (byte)

=for usage

 ($texture, $rightbound, $orig) = gl_font_texture();
 gl_font_texture($texture, $rightbound, $orig);      # all arguments given

=for ref

info not available

=pod

Broadcasts over its inputs.

=for bad

C<gl_font_texture> does not process bad values.
It will set the bad-value flag of all output ndarrays if the flag is set for any of the input ndarrays.

=cut




*gl_font_texture = \&PDL::gl_font_texture;






=head2 gen_arrowheads

=for sig

 Signature: (coords(tri=3,v); uint fromto(ft=2,n); [o] trivertices(tri,nv=CALC(5*$SIZE(n))); uint [o] triindices(trivert=3,ni=CALC(4*$SIZE(n))); float headlen; float width)
 Types: (float)

=for usage

 ($trivertices, $triindices) = gen_arrowheads($coords, $fromto, $headlen, $width);
 gen_arrowheads($coords, $fromto, $trivertices, $triindices, $headlen, $width);    # all arguments given
 ($trivertices, $triindices) = $coords->gen_arrowheads($fromto, $headlen, $width); # method call
 $coords->gen_arrowheads($fromto, $trivertices, $triindices, $headlen, $width);

=for ref

Generate vertices and indices, for triangles, implementing arrowheads.

=pod

Broadcasts over its inputs.

=for bad

C<gen_arrowheads> does not process bad values.
It will set the bad-value flag of all output ndarrays if the flag is set for any of the input ndarrays.

=cut




*gen_arrowheads = \&PDL::gen_arrowheads;






=head2 triangle_normals

=for sig

 Signature: (vertices(tri=3,v); uint faceidx(trivert=3,f); [o] facenorm(tri,f); [o] vertnorm(tri,v))
 Types: (float)

=for usage

 ($facenorm, $vertnorm) = triangle_normals($vertices, $faceidx);
 triangle_normals($vertices, $faceidx, $facenorm, $vertnorm);    # all arguments given
 ($facenorm, $vertnorm) = $vertices->triangle_normals($faceidx); # method call
 $vertices->triangle_normals($faceidx, $facenorm, $vertnorm);

=for ref

Generate normals for faces and vertices in a single scan.

=pod

Broadcasts over its inputs.

=for bad

C<triangle_normals> does not process bad values.
It will set the bad-value flag of all output ndarrays if the flag is set for any of the input ndarrays.

=cut




*triangle_normals = \&PDL::triangle_normals;







# Exit with OK status

1;
