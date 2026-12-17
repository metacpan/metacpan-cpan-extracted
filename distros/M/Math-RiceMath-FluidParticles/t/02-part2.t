#!/usr/bin/perl
use strict;
use warnings;

use Carp qw(croak);
use Test2::V0;
use Math::RiceMath::FluidParticles ();

# The expected bits are the results of the Rust core that the gate writes with the example
# fixture_results (one run of the Rust functions over the generated fixtures); no value is typed here.
my $results = $ENV{RICEMATH_FLUID_PARTICLES_RESULTS};
skip_all 'RICEMATH_FLUID_PARTICLES_RESULTS is not set' if !defined $results || !-r $results;

my %module = (
    drag_basic =>
        [qw(stokes_drag_coefficient oseen_drag_coefficient schiller_naumann_drag_coefficient)],
    drag_curve => [
        qw(clift_gauvin_drag_coefficient haider_levenspiel_drag_coefficient morrison_drag_coefficient)
    ],
    drag_simple => [
        qw(cheng_drag_coefficient khan_richardson_drag_coefficient swamee_ojha_drag_coefficient
            rouse_drag_coefficient)
    ],
    fluidization => [
        qw(ergun_minimum_fluidization_reynolds wen_yu_minimum_fluidization_reynolds
            chitester_minimum_fluidization_reynolds grace_minimum_fluidization_reynolds)
    ],
);

my ( %good, %bad );
read_results();

sub read_results {
    open my $fh, '<', $results or croak "$results: $!";
    my @lines = <$fh>;
    close $fh or croak "$results: $!";
    for my $line (@lines) {
        chomp $line;
        my ( $tag, $prec, $name, undef, $enc, $status, $result, $field ) = split /\t/xms, $line;
        next if !defined $tag || $tag ne 'R';
        my $row = {
            args   => [ map { unpack 'd>', pack 'H16', $_ } split /,/xms, $enc ],
            status => $status,
            result => $result,
            field  => $field
        };
        if   ( $status == 0 ) { push @{ $good{$prec}{$name} }, $row }
        else                  { push @{ $bad{$prec}{$name} },  $row }
    }
    return;
}

sub bits { return unpack 'H16', pack 'd>', shift }

check_bits();

sub check_bits {
    for my $mod ( sort keys %module ) {
        for my $base ( @{ $module{$mod} } ) {
            for my $prec (qw(f64 f32)) {
                my $name = $prec eq 'f32' ? "${base}_f32" : $base;
                my $code = Math::RiceMath::FluidParticles->can($name)
                    or do { fail("$name exists"); next };
                my @rows = @{ $good{$prec}{$base} // [] };
                ok( @rows >= 2, "$name has two valid fixture rows" );
                for my $row ( @rows[ 0 .. 1 ] ) {
                    next if !$row;
                    is( bits( $code->( @{ $row->{args} } ) ),
                        $row->{result}, "$name: Rust bits for @{ $row->{args} }" );
                }
            }
        }
    }
    return;
}

# One error case for each module: the class, and the fields of the C detail.
my %class = ( 1 => 'InvalidInput', 2 => 'OutOfRange', 3 => 'NoValue' );
for my $mod ( sort keys %module ) {
    my ($base) = @{ $module{$mod} };
    my ($row)  = grep { ( $_->{status} & 255 ) <= 3 } @{ $bad{f64}{$base} // [] };
    ok( $row, "$mod: an error row for $base" ) or next;
    my $kind = $row->{status} & 255;
    my $err  = dies { Math::RiceMath::FluidParticles->can($base)->( @{ $row->{args} } ) };
    my $want = "Math::RiceMath::FluidParticles::Error::$class{$kind}";
    isa_ok( $err, [ $want, 'Math::RiceMath::FluidParticles::Error' ], "$mod: class" );
    is( $err->status, $row->{status},                              "$mod: status" );
    is( $err->kind,   $kind,                                       "$mod: kind" );
    is( $err->field,  $row->{field} eq q{-} ? q{} : $row->{field}, "$mod: field of the C detail" );
    is( $err->position, ( $row->{status} >> 8 ) - 1,               "$mod: position" );
    like( $err->reason, qr/\S/xms, "$mod: reason" );
    like( "$err",       qr/\S/xms, "$mod: stringifies" );
}

# Every exported name has POD.
open my $pm, '<', $INC{'Math/RiceMath/FluidParticles.pm'} or croak "pod: $!";
my $text = do { local $/ = undef; <$pm> };
close $pm or croak "pod: $!";
my @heads  = $text =~ /^=head2[^\S\n]+(.*?)(?=\n\n)/gsxm;
my @export = @Math::RiceMath::FluidParticles::EXPORT_OK;
ok( @export >= 28, 'names are exported' );
for my $name (@export) {
    ok( ( scalar grep {/(?<![\w])\Q$name\E(?![\w])/xms} @heads ), "POD for $name" );
}
like( $text, qr/^=head1\s+ERRORS/xm, 'POD has ERRORS' );

done_testing;
