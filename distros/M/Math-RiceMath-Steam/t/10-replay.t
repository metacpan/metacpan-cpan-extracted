package main;

use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Carp       qw(croak);
use Replay     ();
use File::Temp qw(tempfile);
use IPC::Open3 qw(open3);
use Symbol     qw(gensym);

# Given no results path, when replay starts, then it names the required variable.
plan( skip_all => 'repository checkout required and RICEMATH_STEAM_RESULTS unset' )
    if !defined $ENV{RICEMATH_STEAM_RESULTS} && !-e "$Bin/../../.git";
my $path = $ENV{RICEMATH_STEAM_RESULTS}
    or croak 'RICEMATH_STEAM_RESULTS must name the Rust fixture results file';

# Given Rust R records, when public Perl subs run, then status, bits and field agree.
my $report = Replay::replay($path);
note($_) for @{ $report->{differences} };
note("Perl replay: $report->{rows} rows, $report->{failures} differences");
is( $report->{failures}, 0, 'every R line has equal status, bits and detail field' );

# Given END and the function table, when counted, then every function has records.
is( $report->{rows}, $report->{end}, 'R count equals END' );
for my $name ( Replay::function_names() ) {
    for my $type (qw(f64 f32)) {
        ok( $report->{seen}{"$name/$type"}, "$name $type has a line" );
    }
}

# Given the required variable is unset, when this script starts, then it fails
# and names the variable. The child stops before it can start another child.
{
    local $ENV{RICEMATH_STEAM_RESULTS} = undef;
    delete $ENV{RICEMATH_STEAM_RESULTS};
    my $stderr = gensym;
    my $pid = open3( my $input, my $output, $stderr, $^X, '-I', "$Bin/../lib", "$Bin/10-replay.t" );
    close $input or croak "Child input: $!";
    my $message = do { local $/ = undef; <$stderr> };
    close $stderr or croak "Child stderr: $!";
    close $output or croak "Child stdout: $!";
    waitpid $pid, 0;
    isnt( $?, 0, 'missing environment variable fails' );
    like( $message, qr/RICEMATH_STEAM_RESULTS/xms, 'failure names required variable' );
}

# Given changed values in native records, when replayed, then differences are
# counted and only the first ten are retained for diagnostics.
{
    open my $native, '<', $path or croak "Native results: $!";
    my $line = <$native>;
    close $native or croak "Native results: $!";
    chomp $line;
    my @columns   = split /\t/xms, $line;
    my @mutations = (
        [ status => 6, $columns[6] + 1 ],
        [ field  => 7, $columns[7] . 'changed' ],
        [ bits   => 5, ( $columns[5] =~ /\A0/xms ? '1' : '0' ) . substr( $columns[5], 1 ) ],
    );
    for my $mutation (@mutations) {
        my ( $name, $index, $value ) = @{$mutation};
        my @changed_columns = @columns;
        $changed_columns[$index] = $value;
        my ( $sample, $sample_path ) = tempfile( UNLINK => 1 );
        print {$sample} join( qq{\t}, @changed_columns ), qq{\n} for 1 .. 12;
        print {$sample} "END 12\n";
        close $sample or croak "Changed results: $!";
        my $changed = Replay::replay($sample_path);
        is( $changed->{failures},                12, "changed $name is rejected for every row" );
        is( scalar @{ $changed->{differences} }, 10, "$name: first ten differences retained" );
    }
}

done_testing;

1;
