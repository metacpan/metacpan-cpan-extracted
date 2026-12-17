package main;
use strict;
use warnings;
use Carp qw(croak);
use if !$^C, 'Test2::V0';
## no critic (Modules::ProhibitConditionalUseStatements) -- Syntax checks run without optional test dependencies.
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
my $dist = dirname( dirname( abs_path(__FILE__) ) );
my $repo = dirname($dist);
plan( skip_all => 'repository checkout required for generated replay results' )
    if !-e "$repo/.git"
    && !$ENV{RICEMATH_ROOTS_CATALOG}
    && !grep { /\ARICEMATH_.*_RESULTS\z/x && $ENV{$_} } keys %ENV;
require lib;
lib->import("$dist/t/lib");
require Replay;
Replay->import(qw(catalog fixtures run_record signature routes callback));
my ( $problems, $records ) = catalog();
{
    local $ENV{RICEMATH_ROOTS_CATALOG} = undef;
    my $ok = eval { catalog(); 1; };
    ok( !$ok, 'missing catalog fails' );
    like( $@, qr/RICEMATH_ROOTS_CATALOG/x, 'missing catalog names variable' );
}
my ( @native, @perl, %results, %calls, %families );
my $perl_count = 0;

sub replay_catalog {
    for my $f ( @{$records} ) {
        my $p      = $problems->{ $f->[2] };
        my $method = $f->[0] eq 'E' ? 'expand_bracket' : $f->[3];
        my $label  = "$p->[0] $method $f->[1]";
        my @wanted = @{$f}[ ( $f->[0] eq 'E' ? 5 : 4 ) .. $#{$f} ];
        my ( $r, $e ) = run_record( $f, $p, 0 );
        my $actual = signature( $f, $r, $e );
        push @native, $label if join( q{|}, @{$actual} ) ne join q{|}, @wanted;
        $results{ $f->[1] }{ $p->[0] }{$method} = [ $r, $e ] if $f->[0] eq 'R';
        $calls{"$f->[1] $method"}               = 1;
        next if !callback( $p, $method );
        $families{ $p->[1] } = 1;
        ( $r, $e ) = run_record( $f, $p, 1 );
        $actual = signature( $f, $r, $e );
        push @perl, $label if join( q{|}, @{$actual} ) ne join q{|}, @wanted;
        ++$perl_count;
    }
    for my $type (qw(f64 f32)) {
        for my $method (
            qw(bisect brent toms748 chandrupatla itp ridders newton halley expand_bracket))
        {
            ok( $calls{"$type $method"}, "native coverage $type $method" );
        }
    }
    is( scalar keys %families, 10, 'all ten arithmetic families' );
    is( scalar @native,        0,  'native callbacks: every R and E status and bit pattern' );
    note( join "\n", @native[ 0 .. ( $#native < 9 ? $#native : 9 ) ] ) if @native;
    is( scalar @perl, 0, 'Perl callbacks: arithmetic families have equal bits' );
    note( join "\n", @perl[ 0 .. ( $#perl < 9 ? $#perl : 9 ) ] ) if @perl;
    note( scalar( @{$records} ) . " native R/E lines; $perl_count Perl R/E lines" );
    done_testing();
    return;
}
subtest( 'catalog callbacks', \&replay_catalog );
my @route_fail;

for my $type (qw(f64 f32)) {
    my $rows = fixtures( $type eq 'f64' ? 'problems.tsv' : 'problems_f32.tsv' );
    is( scalar @{$rows}, $type eq 'f64' ? 204 : 193, "$type fixture rows" );
    my $count = 0;
    for my $row ( @{$rows} ) {
        my $methods = $results{$type}{ $row->[0] } or croak "unmatched fixture $row->[0]";
        for my $method ( sort keys %{$methods} ) {
            my ( $r, $e ) = @{ $methods->{$method} };
            my @fail = $e ? ('solver error') : routes( $row, $type, $r );
            push @route_fail, "$row->[0] $method $type: @fail" if @fail;
            ++$count;
        }
    }
    note("$type: $count solver fixture lines through routes O and X");
}
is( scalar @route_fail, 0, 'fixtures: all solver results pass O and X' );
note( join "\n", @route_fail[ 0 .. ( $#route_fail < 9 ? $#route_fail : 9 ) ] ) if @route_fail;
done_testing();
1;
