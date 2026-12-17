package Replay;
use 5.020;
use strict;
use warnings;
use autodie                  qw(open close);
use Carp                     ();
use Math::RiceMath::Sections ();

my @SECTION = qw(area cx cy ixx iyy ixy polar i1 i2 theta rx ry r1 r2
    c_left c_right c_bottom c_top zx_bottom zx_top zy_left zy_right zpx zpy);
my @SHAPES = qw(rectangle circle hollow_circle hollow_rectangle ellipse hollow_ellipse
    triangle trapezoid regular_polygon circular_sector circular_segment semicircle
    i_shape i_shape_symmetric channel tee angle angle_equal z_shape composite polygon);

# Function table: public sub name, result fields, positions of integer arguments.
my %FUNCTION = (
    ( map { $_ => [ $_, \@SECTION, [] ] } @SHAPES ),
    (   map { $_ => [ $_, [], [] ] }
            qw(torsion_circle torsion_hollow_circle torsion_ellipse
            torsion_equilateral_triangle torsion_rectangle torsion_thin_wall_closed
            torsion_thin_wall_open_approx)
    ),
    polygon_plastic => [ 'polygon_plastic', [qw(zpx zpy x_pna y_pna)], [] ],
    shift           => [ 'shift',           [qw(ixx iyy ixy)],         [] ],
    rotate          => [ 'rotate',          [qw(ixx iyy ixy)],         [] ],
    principal       => [ 'principal',       [qw(i1 i2 theta)],         [] ],
);
$FUNCTION{regular_polygon}[2] = [0];

sub fixture_functions {
    my @names = sort grep { !/\A(?:shift|rotate|principal)\z/xms } keys %FUNCTION;
    return @names;
}

sub public_functions {
    return map { ( $_, $_ . '_f32' ) } sort keys %FUNCTION;
}

# Native rows store both precisions as f64 containers, including widened f32 results.
sub from_bits {
    my ($hex) = @_;
    Carp::croak('invalid bit pattern') if $hex !~ /\A[0-9a-f]{16}\z/xms;
    return unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H16', $hex;
}
sub to_bits   { my ($value) = @_; return unpack 'H16', pack 'Q>', unpack 'Q<', pack 'd<', $value }
sub round_f32 { my ($value) = @_; return unpack 'f<',  pack 'L<', unpack 'L<', pack 'f<', $value }

sub read_records {
    my $path = $ENV{RICEMATH_SECTIONS_RESULTS};
    Carp::croak('RICEMATH_SECTIONS_RESULTS must name the Rust fixture results file')
        if !defined $path || !length $path;
    open my $in, '<', $path;
    my @lines = <$in>;
    close $in;
    my ( @rows, $end );
    for my $line (@lines) {
        chomp $line;
        Carp::croak('record after END') if defined $end;
        if ( $line =~ /\AEND[ ]([0-9]+)\z/xms ) { $end = 0 + $1; next }
        my @row = split /\t/xms, $line, -1;
        Carp::croak('invalid R record')  if @row != 8 || shift(@row) ne 'R';
        Carp::croak('unknown precision') if $row[0] !~ /\Af(?:32|64)\z/xms;
        Carp::croak('unknown function')  if !exists $FUNCTION{ $row[1] };
        Carp::croak('unknown status')    if $row[4] !~ /\A[0-4]\z/xms;
        push @rows, \@row;
    }
    Carp::croak('missing END count') if !defined $end;
    return ( \@rows, $end );
}

sub pairs {
    my @flat = @_;
    Carp::croak('incomplete pair') if @flat % 2;
    my @pairs;
    push @pairs, [ splice @flat, 0, 2 ] while @flat;
    return \@pairs;
}

sub arguments {
    my ( $item, $text ) = @_;
    my @args = $text eq '-' ? () : map { from_bits($_) } split /,/xms, $text;
    $args[$_] = int $args[$_] for @{ $FUNCTION{$item}[2] };
    return ( pairs(@args) )
        if $item eq 'polygon'
        || $item eq 'polygon_plastic'
        || $item eq 'torsion_thin_wall_open_approx';
    return ( shift(@args), pairs(@args) ) if $item eq 'torsion_thin_wall_closed';
    if ( $item eq 'composite' ) {
        Carp::croak('incomplete composite part') if @args % 11;
        my @parts;
        while (@args) {
            my @part = splice @args, 0, 11;
            push @parts,
                {
                shape  => int $part[0],
                params => [ @part[ 1 .. 6 ] ],
                dx     => $part[7],
                dy     => $part[8],
                angle  => $part[9],
                weight => $part[10]
                };
        }
        return ( \@parts );
    }
    if ( $item =~ /\A(?:shift|rotate|principal)\z/xms ) {
        my @moments = splice @args, 0, 3;
        return ( { ixx => $moments[0], iyy => $moments[1], ixy => $moments[2] }, @args );
    }
    return @args;
}

sub _error_code {
    my ( $item, $kind, $field ) = @_;
    return $kind       if $kind != 1;
    return $kind + 256 if $item eq 'composite';
    my @names = $item =~ /\Apolygon/xms ? ('vertices') : _parameter_names($item);
    for my $i ( 0 .. $#names ) {
        return $kind + 256 * ( $i + 1 ) if $names[$i] eq $field;
    }
    return $kind;
}

sub replay {
    my ($row) = @_;
    my ( $kind, $item, $case, $text, $status, $out, $field ) = @{$row};
    my ( $name, $fields ) = @{ $FUNCTION{$item} };
    $name .= '_f32' if $kind eq 'f32';
    my $sub  = Math::RiceMath::Sections->can($name) or Carp::croak("missing public sub $name");
    my @args = arguments( $item, $text );
    my $result;
    my $ok = eval { $result = $sub->(@args); 1 };

    if ( !$ok ) {
        my $error = $@;
        Carp::croak("unexpected exception: $error")
            if !ref $error || !$error->isa('Math::RiceMath::Sections::Error');
        Carp::croak('status kind differs') if $error->kind != $status;
        my $expected = $field eq '-' ? q{} : $field;
        Carp::croak('detail field differs')     if $error->field ne $expected;
        Carp::croak('error record has results') if $out ne '-';
        my $code = _error_code( $item, $status, $field );
        Carp::croak('encoded status differs') if $error->status != $code;
        return 1;
    }
    Carp::croak('expected error, got success') if $status != 0;
    my @values = @{$fields} ? map { $result->{$_} } @{$fields} : ($result);
    my $bits   = join ',', map { to_bits($_) } @values;
    Carp::croak("result bits differ: $bits != $out") if $bits ne $out;
    return 1;
}

sub _parameter_names {
    my ($item) = @_;
    my %names = (
        rectangle        => 'width height',
        circle           => 'diameter',
        hollow_circle    => 'diameter thickness',
        hollow_rectangle => 'width height thickness',
        ellipse          => 'width height',
        hollow_ellipse   => 'width height inner_width inner_height',
        triangle         => 'base height apex_offset',
        trapezoid        => 'bottom_width top_width height',
        regular_polygon  => 'sides circumradius',
        circular_sector  => 'radius half_angle',
        circular_segment => 'radius half_angle',
        semicircle       => 'diameter',
        i_shape => 'depth top_width top_thickness bottom_width bottom_thickness web_thickness',
        i_shape_symmetric             => 'depth flange_width flange_thickness web_thickness',
        channel                       => 'depth flange_width flange_thickness web_thickness',
        tee                           => 'depth flange_width flange_thickness web_thickness',
        angle                         => 'leg_x leg_y thickness',
        angle_equal                   => 'leg thickness',
        z_shape                       => 'depth flange_width flange_thickness web_thickness',
        torsion_circle                => 'diameter',
        torsion_hollow_circle         => 'diameter thickness',
        torsion_ellipse               => 'width height',
        torsion_equilateral_triangle  => 'side',
        torsion_rectangle             => 'width height',
        torsion_thin_wall_closed      => 'enclosed_area segments',
        torsion_thin_wall_open_approx => 'segments',
    );
    return split /\s+/xms, $names{$item};
}
1;
__END__

=head1 NAME

Replay - Native fixture decoding and public Perl API comparison

=head1 DESCRIPTION

Reads C<RICEMATH_SECTIONS_RESULTS> and checks result bits, status codes and
core detail names through L<Math::RiceMath::Sections>.

=cut
