#!/usr/bin/env perl
use strict;
use warnings;

use Test::More;
use JSON::MaybeXS qw( decode_json );

my $script = 'bin/mborg';
my $user   = 'test@example.com';

subtest 'bin/mborg kompiliert' => sub {
    my $output = qx{$^X -Ilib -c $script 2>&1};
    is( $?, 0, 'perl -c meldet keinen Fehler' ) or diag $output;
    like( $output, qr/syntax OK/, 'Syntaxpruefung bestanden' );
};

subtest 'pp gibt das API-Ergebnis als JSON aus' => sub {
    my $output = qx{$^X -It/stub -Ilib $script --user=$user --password=secret account list 2>&1};
    is( $?, 0, 'mborg beendet sich ohne Fehler' ) or diag $output;

    my $data = eval { decode_json($output) };
    ok( !$@, 'Ausgabe ist gueltiges JSON' ) or diag $output;

    is_deeply(
        $data,
        { accounts => [ { account => 'user@example.com', active => 1 } ] },
        'API-Ergebnis wird vollstaendig ausgegeben',
    );
};

subtest 'ein Befehl meldet sich vor dem API-Aufruf an' => sub {
    my $output = qx{$^X -It/stub -Ilib $script --user=$user --password=secret account list 2>&1};
    is( $?, 0, 'account list ohne vorheriges login laeuft durch' ) or diag $output;
    unlike( $output, qr/not authenticated/, 'der Aufruf geht mit Session raus' );
};

subtest 'die Session endet mit dem Befehl, ohne Warnung' => sub {
    my $log = "t/07-mborg.calls.$$";
    my $cmd = "MBORG_CALL_LOG=$log $^X -It/lib -MMborgFakeIO -Ilib $script --user=$user --password=secret account list 2>&1";

    unlink $log;
    my $output = qx{$cmd};
    is( $?, 0, 'account list laeuft durch' ) or diag $output;
    is( _calls($log), 'auth account.list deauth', 'auth, Aufruf, dann deauth an das Backend' );
    unlike( $output, qr/global destruction|in cleanup/, 'keine Warnung auf stderr' );

    unlink $log;
    $output = qx{MBORG_FAIL=1 $cmd};
    isnt( $?, 0, 'ein fehlgeschlagener Befehl behaelt seinen Fehlerstatus' );
    is( _calls($log), 'auth account.list deauth', 'auch nach dem Fehler geht deauth raus' );
    unlike( $output, qr/global destruction|in cleanup/, 'keine Warnung auf stderr' );

    unlink $log;
    $output = qx{MBORG_CALL_LOG=$log $^X -It/lib -MMborgFakeIO -Ilib $script --user=$user --password=secret logout 2>&1};
    unlike( $output, qr/global destruction|in cleanup/, 'logout ohne Warnung' );
    unlink $log;
};

sub _calls {
    my ($file) = @_;
    open my $fh, '<', $file or return "(kein Log: $!)";
    chomp( my @m = <$fh> );
    return join ' ', @m;
}

done_testing;
