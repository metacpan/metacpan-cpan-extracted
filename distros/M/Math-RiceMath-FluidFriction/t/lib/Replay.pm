package Replay;

use strict;
use warnings;

use Carp qw(croak);
use Exporter 'import';

our @EXPORT_OK = qw(read_results call_row bits_of from_bits argument_names);

my %PACK = ( f64 => [ 'd<', 'Q<' ], f32 => [ 'f<', 'L<' ] );

# Order of Method::ALL in the Rust core. The integer argument of friction_factor_with is the
# position here.
my @METHODS = qw(
    laminar colebrook clamond blasius prandtl_von_karman_nikuradse von_karman moody
    alshul_1952 wood_1966 churchill_1973 eck_1973 jain_1976 swamee_jain_1976
    churchill_1977 chen_1979 round_1980 shacham_1980 barr_1981 zigrang_sylvester_1
    zigrang_sylvester_2 haaland serghides_1 serghides_2 tsal_1989 manadilli_1997
    romeo_2002 sonnad_goudar_2006 rao_kumar_2007 buzzelli_2008 avci_karagoz_2009
    papaevangelo_2010 brkic_2011_1 brkic_2011_2 fang_2011
);
my %METHOD_ID = map { $METHODS[$_] => $_ } 0 .. $#METHODS;

# Function name to argument names; the integer argument is "method".
my %ARGS = (
    laminar                      => [qw(re)],
    blasius                      => [qw(re)],
    prandtl_von_karman_nikuradse => [qw(re)],
    von_karman                   => [qw(ed)],
    friction_factor_with         => [qw(method re ed)],
    darcy_weisbach               => [qw(fd l d rho v)],
    one_phase_dp                 => [qw(m rho mu d roughness l)],
);
$ARGS{$_} //= [qw(re ed)] for ( @METHODS, 'friction_factor' );

sub argument_names {
    my ($name) = @_;
    return $ARGS{$name};
}

sub from_bits {
    my ( $prec, $hex ) = @_;
    my $bytes = reverse pack 'H*', $hex;
    return unpack $PACK{$prec}[0], $bytes;
}

sub bits_of {
    my ( $prec, $value ) = @_;
    return unpack 'H*', reverse pack $PACK{$prec}[0], $value;
}

# Parse one line of either format: "R kind prec ... status value d1 d2 d3" or the short form.
sub parse_line {
    my ($line) = @_;
    chomp $line;
    my @f = split /\t/xms, $line, -1;
    my $detailed = @f && $f[0] eq 'R';
    shift @f if $detailed;
    my ( $kind, @rest ) = @f;
    return if !defined $kind || $kind !~ /\A[FWPQ]\z/xms;
    my %row = ( kind => $kind );

    if ($detailed) {
        croak "short detailed line: $line" if @rest < 6;
        $row{details} = [ splice @rest, -3 ];
    }
    my $prec = shift @rest;
    $row{value}  = pop @rest;
    $row{status} = pop @rest;
    $row{prec}   = $prec;
    croak "bad precision in: $line" if !exists $PACK{$prec};
    if ( $kind eq 'F' || $kind eq 'W' ) {
        my ( $name, $re, $ed ) = @rest;
        $row{name}   = $kind eq 'W' ? 'friction_factor_with' : $name;
        $row{method} = $name if $kind eq 'W';
        $row{bits}   = { re => $re, ed => $ed };
    }
    else {
        $row{name} = $kind eq 'P' ? 'one_phase_dp' : 'darcy_weisbach';
        $row{bits} = {};
        @{ $row{bits} }{ @{ $ARGS{ $row{name} } } } = @rest;
    }
    return \%row;
}

sub read_results {
    my ($path) = @_;
    open my $fh, '<', $path or croak "cannot open $path: $!";
    my @lines = <$fh>;
    close $fh or croak "cannot close $path: $!";
    my ( @rows, $end );
    for my $line (@lines) {
        if ( $line =~ /\AEND\t(\d+)\s*\z/xms ) {
            $end = $1;
            next;
        }
        my $row = parse_line($line);
        push @rows, $row if $row;
    }
    return ( \@rows, $end );
}

# Call the public sub of a row; returns the observed status, value bits and details.
sub call_row {
    my ( $package, $row ) = @_;
    my $suffix = $row->{prec} eq 'f32' ? '_f32' : q{};
    my $code   = $package->can( $row->{name} . $suffix ) or croak "no sub $row->{name}$suffix";
    my @names  = @{ $ARGS{ $row->{name} } };
    my @args;
    for my $i ( 0 .. $#names ) {
        if ( $names[$i] eq 'method' ) {
            push @args, $METHOD_ID{ $row->{method} };
        }
        else {
            push @args, from_bits( $row->{prec}, $row->{bits}{ $names[$i] } );
        }
    }
    my $value = eval { $code->(@args) };
    my $err   = $@;
    return ( 0, bits_of( $row->{prec}, $value ), [qw(- - -)] ) if !$err;
    croak "unexpected error: $err"                             if !ref $err || !$err->can('status');
    my $position = $err->position;
    my $field    = defined $position && $position >= 0 ? ( $names[$position] // q{-} ) : q{-};
    return ( $err->status, q{-}, [ $field, $err->reason // q{-}, q{-} ] );
}

1;

__END__

=head1 NAME

Replay - helpers of the fixture replay test

=head1 DESCRIPTION

Reads the results file of the Rust core and calls the public subs of
Math::RiceMath::FluidFriction with the same bits. Test helper only.

=cut
