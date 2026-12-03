#!/usr/bin/perl
# Regenerate lib/Vips/Const.pm from the installed libvips:
#
#   perl -Mblib tools/gen-const.pl > lib/Vips/Const.pm
#
# To add an enum: add a [tag, GType, prefix] row below, regenerate, and add
# the tag to %GROUP in t/const.t.
use strict;
use warnings;
use Text::Wrap ();
use Vips::Image;
my @groups = (
  [direction => 'VipsDirection', 'VIPS_DIRECTION'],
  [format => 'VipsBandFormat', 'VIPS_FORMAT'],
  [interpretation => 'VipsInterpretation', 'VIPS_INTERPRETATION'],
  [coding => 'VipsCoding', 'VIPS_CODING'],
  [kernel => 'VipsKernel', 'VIPS_KERNEL'],
  [angle => 'VipsAngle', 'VIPS_ANGLE'],
  [angle45 => 'VipsAngle45', 'VIPS_ANGLE45'],
  [extend => 'VipsExtend', 'VIPS_EXTEND'],
  [align => 'VipsAlign', 'VIPS_ALIGN'],
  [compass_direction => 'VipsCompassDirection', 'VIPS_COMPASS_DIRECTION'],
  [interesting => 'VipsInteresting', 'VIPS_INTERESTING'],
  [size => 'VipsSize', 'VIPS_SIZE'],
  [operation_math => 'VipsOperationMath', 'VIPS_OPERATION_MATH'],
  [operation_math2 => 'VipsOperationMath2', 'VIPS_OPERATION_MATH2'],
  [operation_round => 'VipsOperationRound', 'VIPS_OPERATION_ROUND'],
  [operation_relational => 'VipsOperationRelational', 'VIPS_OPERATION_RELATIONAL'],
  [operation_boolean => 'VipsOperationBoolean', 'VIPS_OPERATION_BOOLEAN'],
  [operation_complex => 'VipsOperationComplex', 'VIPS_OPERATION_COMPLEX'],
  [operation_complexget => 'VipsOperationComplexget', 'VIPS_OPERATION_COMPLEXGET'],
  [operation_morphology => 'VipsOperationMorphology', 'VIPS_OPERATION_MORPHOLOGY'],
  [blend_mode => 'VipsBlendMode', 'VIPS_BLEND_MODE'],
  [precision => 'VipsPrecision', 'VIPS_PRECISION'],
  [access => 'VipsAccess', 'VIPS_ACCESS'],
  [fail_on => 'VipsFailOn', 'VIPS_FAIL_ON'],
  [foreign_keep => 'VipsForeignKeep', 'VIPS_FOREIGN_KEEP'],
  [foreign_dz_container => 'VipsForeignDzContainer', 'VIPS_FOREIGN_DZ_CONTAINER'],
);
my (@const, @tags, @types, @pod);
for my $g (@groups) {
  my ($tag, $type, $prefix) = @$g;
  push @types, sprintf "    %-24s => '%s',\n", $type, $tag;
  my @v = Vips::Operation::_enum_values($type);
  my @names;
  push @const, "    # $type\n";
  while (my ($nick, $val) = splice @v, 0, 2) {
    next if $nick =~ /^(last|error|notset)$/;
    (my $n = uc $nick) =~ tr/-/_/;
    my $name = "${prefix}_$n";
    push @const, sprintf "    %-40s => %d,\n", $name, $val;
    push @names, $name;
  }
  push @tags, "    $tag => [qw(\n" . join('', map { "        $_\n" } @names) . "    )],\n";
  local $Text::Wrap::columns = 76;
  push @pod, "=item :$tag\n\n"
    . Text::Wrap::wrap('', '', "C<$type>: " . join(', ', @names) . '.') . "\n\n";
}
my $version = $Vips::VERSION;
print <<"PM";
package Vips::Const;

# Generated from libvips by tools/gen-const.pl and checked by t/const.t;
# documentation at the end.

use strict;
use warnings;
use Exporter 'import';

our \$VERSION = '$version';

use constant {
${\ join("", @const)}};

our %EXPORT_TAGS = (
${\ join("", @tags)});

# libvips enum / flags GType => export tag; the constants of a tag are named
# VIPS_<TAG>_<VALUE>. Used by the operation documentation generator.
our %ENUM_TYPES = (
${\ join("", @types)});

{
    my %seen;
    our \@EXPORT_OK = grep { !\$seen{\$_}++ } map { \@\$_ } values %EXPORT_TAGS;
    \$EXPORT_TAGS{all} = [ \@EXPORT_OK ];
}

1;

__END__

=head1 NAME

Vips::Const - integer constants for libvips enums and flags

=head1 SYNOPSIS

    use Vips::Const qw(:kernel :direction :format);

    \$image->resize(0.5, kernel => VIPS_KERNEL_LANCZOS3);
    \$image->flip(VIPS_DIRECTION_HORIZONTAL);
    print "8-bit\\n" if \$image->format == VIPS_FORMAT_UCHAR;

    use Vips::Const qw(:all);    # every constant

=head1 DESCRIPTION

Pass these constants wherever an operation expects an enum or flags value.
Strings (libvips nicks such as C<'lanczos3'>) are not accepted.

Enum values returned by libvips (C<< \$image->format >>,
C<< \$image->interpretation >>, ...) are plain integers and can be compared
with these constants. Flags are combined with C<|>.

Names follow the libvips C API in upper case: C<VIPS_INTERPRETATION_sRGB>
is C<VIPS_INTERPRETATION_SRGB> here. Nothing is exported by default; import
constants by name or by tag. L<Vips::Operations> shows which enum each
operation argument takes.

The values are fixed by the libvips ABI, so the module is the same whatever
libvips Vips is built with. A constant for a value that the installed
libvips doesn't know yet is rejected by the operation that receives it.

=head1 EXPORT TAGS

=over 4

${\ join("", @pod)}=item :all

All of the above.

=back

=head1 SEE ALSO

L<Vips>, L<Vips::Image>, L<Vips::Operations>.

=cut
PM
