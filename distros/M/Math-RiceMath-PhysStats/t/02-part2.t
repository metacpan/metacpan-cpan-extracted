package main;
use 5.020;
use strict;
use warnings;
require Test2::V0;
Test2::V0->import;
use autodie                   qw(open close);
use FindBin                   qw($Bin);
use Math::RiceMath::PhysStats ();

# Given no Platypus or library, when the module loads, then exports remain available.
my $load_only = <<'PERL';
BEGIN { unshift @INC, sub { die "eager FFI\n" if $_[1] =~ m{\AFFI/Platypus}; return; }; }
require Math::RiceMath::PhysStats;
exit !Math::RiceMath::PhysStats->can('normal_sf');
PERL
{
    local $ENV{RICEMATH_PHYSSTATS_LIB}  = undef;
    local $ENV{RICEMATH_PHYS_STATS_LIB} = "$Bin/absent-library";
    is( system( $^X, "-I$Bin/../lib", '-e', $load_only ), 0, 'module loads without FFI setup' );
}

my @NAMES = qw(
    asimov_discovery_z asimov_discovery_z_unc asimov_exclusion_z
    normal_sf normal_cdf z_from_p
    p_value_from_q p_value_q_tilde cls_from_q expected_cls_limit
    gross_vitells_p_global trials_factor sidak_p_global
    li_ma_z onoff_profile_b onoff_q
);
my @MODULE     = ( ('asimov') x 3, ('normal') x 3, ('asymptotic') x 4, ('lee') x 3, ('onoff') x 3 );
my %KIND_CLASS = ( 1 => 'InvalidInput', 2 => 'NoValue' );
my $ERROR      = 'Math::RiceMath::PhysStats::Error';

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
        next if $id >= @NAMES;
        my @args = map { decode($_) } split /,/xms, $args;
        my $ints = $NAMES[$id] =~ /\A (?: li_ma_z | onoff_ ) /xms ? 2 : 0;
        $args[$_] = int $args[$_] for 0 .. $ints - 1;
        my @values = $bits eq q{-} ? () : map { decode($_) } split /,/xms, $bits;
        push @rows,
            {
            name   => $NAMES[$id] . ( $kind eq 'f32' ? '_f32' : q{} ),
            id     => $id,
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
    return ref $got ? [ @{$got}{qw(p z)} ] : [$got];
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
ok( @Math::RiceMath::PhysStats::EXPORT_OK >= 2 * @NAMES, 'two names for each function' );
ok( $heading{s/_f32\z//xmsr}, "POD for $_" ) for @Math::RiceMath::PhysStats::EXPORT_OK;
ok( scalar grep( {/\A=head1\sERRORS/xms} @pod_lines ), 'POD has ERRORS' );

# Given an absent library, when its path is asked, then the error names both places.
{
    local $ENV{RICEMATH_PHYSSTATS_LIB}  = undef;
    local $ENV{RICEMATH_PHYS_STATS_LIB} = "$Bin/absent-library";
    my $error = dies( sub { Math::RiceMath::PhysStats::FFI::library_path() } );
    ok( ref $error && $error->isa("${ERROR}::LibraryNotFound"), 'LibraryNotFound class' );
    like( "$error", qr/absent-library.*target.release/xms, 'the message names both places' );
    my $call_error = dies( sub { Math::RiceMath::PhysStats::normal_sf(0) } );
    ok( ref $call_error && $call_error->isa("${ERROR}::LibraryNotFound"),
        'first call checks path' );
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
        next if $module_seen{ $MODULE[ $row->{id} ] }++;
        my $error = dies( sub { call_row($row) } );
        my $class = "${ERROR}::" . $KIND_CLASS{ $row->{status} & 255 };
        my $slot  = $row->{status} >> 8;
        ok( ref $error && $error->isa($class), "$row->{name} throws $class" );
        is( $error->status,   $row->{status},            'status of the detail' );
        is( $error->kind,     $row->{status} & 255,      'kind of the detail' );
        is( $error->field,    $row->{field},             'field of the detail' );
        is( $error->position, $slot ? $slot - 1 : undef, 'position of the detail' );
        ok( length $error->kind_name && length $error->reason, 'names and reason are set' );
        is( "$error", $error->message, 'the object stringifies to its message' );
    }
    is( scalar keys %module_seen, 5, 'one error case for each module' );
}
done_testing();
1;
