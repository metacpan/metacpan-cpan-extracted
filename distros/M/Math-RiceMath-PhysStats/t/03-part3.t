package main;
use 5.020;
use strict;
use warnings;
require Test2::V0;
Test2::V0->import;
use autodie                   qw(open close);
use FindBin                   qw($Bin);
use Math::RiceMath::PhysStats ();

my @NAMES = qw(
    poisson_pmf poisson_cdf poisson_sf
    cls_values cls_upper_limit cls_expected_limits
    discovery_p_value lr_discovery_z discovery_count
    fc_acceptance fc_interval
    upper_limit lower_limit central_interval
);
my $FIRST  = 16;    # function number of the first name
my @MODULE = ( ('poisson') x 3, ('cls') x 3, ('counting') x 3, ('fc_poisson') x 2, ('limits') x 3 );
my %KIND_CLASS = ( 1 => 'InvalidInput', 2 => 'NoValue' );
my $ERROR      = 'Math::RiceMath::PhysStats::Error';
my %NO_COUNT   = map { $_ => 1 } qw(cls_expected_limits discovery_count fc_acceptance);

sub decode {
    my ($hex) = @_;
    return unpack 'd>', pack 'H*', $hex;
}

# Rows of one run of the Rust core, written by the gate: no value is typed here.
sub read_rows {
    open my $fh, '<', $ENV{RICEMATH_PHYS_STATS_RESULTS};
    my @lines = <$fh>;
    close $fh;
    my @rows;
    for my $line ( grep {/\AR\t/xms} @lines ) {
        chomp $line;
        my ( undef, $kind, $id, $label, $args, $bits, $status, $field ) = split /\t/xms, $line;
        next if $id < $FIRST || $id >= $FIRST + @NAMES;
        my $base = $NAMES[ $id - $FIRST ];
        my @args = map { decode($_) } split /,/xms, $args;
        $args[0] = int $args[0] if !$NO_COUNT{$base};
        my @values = $bits eq q{-} ? () : map { decode($_) } split /,/xms, $bits;
        push @rows,
            {
            name   => $base . ( $kind eq 'f32' ? '_f32' : q{} ),
            module => $MODULE[ $id - $FIRST ],
            kind   => $kind,
            label  => $label,
            args   => \@args,
            values => \@values,
            status => $status,
            field  => $field eq q{-} ? q{} : $field,
            };
    }
    return @rows;
}

sub call_row {
    my ($row) = @_;
    my $got = Math::RiceMath::PhysStats->can( $row->{name} )->( @{ $row->{args} } );
    return ref $got ? $got : [$got];
}

sub hex_of {
    my ( $kind, @values ) = @_;
    return [ map { unpack 'H*', pack( $kind eq 'f32' ? 'f' : 'd', $_ ) } @values ];
}

# Given the module, when its POD is read, then every exported name has a heading.
open my $pod_fh, '<', "$Bin/../lib/Math/RiceMath/PhysStats.pm";
my @pod_lines = <$pod_fh>;
close $pod_fh;
my %heading = map { $_ => 1 } map {/\w+/xmsg} grep {/\A=head2\s/xms} @pod_lines;
ok( $heading{s/_f32\z//xmsr}, "POD for $_" ) for @Math::RiceMath::PhysStats::EXPORT_OK;
for my $name (@NAMES) {
    ok( Math::RiceMath::PhysStats->can($name),         "$name exists" );
    ok( Math::RiceMath::PhysStats->can("${name}_f32"), "${name}_f32 exists" );
}

if ( !$ENV{RICEMATH_PHYS_STATS_RESULTS} ) {
    diag('RICEMATH_PHYS_STATS_RESULTS is not set: the Rust bit tests are skipped');
}
else {
    my @rows = read_rows();
    my ( %seen, %module_seen );

    # Given two valid inputs of each function, when it runs, then it gives the Rust bits.
    for my $row ( grep { $_->{status} == 0 } @rows ) {
        next if $seen{ $row->{name} }++ >= 2;
        is( hex_of( $row->{kind}, @{ call_row($row) } ),
            hex_of( $row->{kind}, @{ $row->{values} } ),
            "$row->{name} $row->{label} gives the Rust bits"
        );
    }
    is( scalar keys %seen, 2 * @NAMES, 'every function and its f32 twin was tested' );

    # Given one refused input for each module, when the function runs, then it throws the C detail.
    for my $row ( grep { $_->{status} != 0 && $_->{kind} eq 'f64' } @rows ) {
        next if $module_seen{ $row->{module} }++;
        my $error = dies( sub { call_row($row) } );
        my $class = "${ERROR}::" . $KIND_CLASS{ $row->{status} & 255 };
        my $slot  = $row->{status} >> 8;
        ok( ref $error && $error->isa($class), "$row->{name} throws $class" );
        is( $error->status,   $row->{status},            'status of the detail' );
        is( $error->kind,     $row->{status} & 255,      'kind of the detail' );
        is( $error->field,    $row->{field},             'field of the detail' );
        is( $error->position, $slot ? $slot - 1 : undef, 'position of the detail' );
        ok( length $error->kind_name && length $error->reason, 'names and reason are set' );
    }
    is( scalar keys %module_seen, 5, 'one error case for each module' );
}
done_testing();
1;
