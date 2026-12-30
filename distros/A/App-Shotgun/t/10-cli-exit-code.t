#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use File::Temp qw( tempdir );
use File::Spec;

# shotgun promises an exit code above 0 when a run fails. A target that
# refuses the connection fails the run without any network or server.
my $dir = tempdir( CLEANUP => 1 );
my $file = File::Spec->catfile( $dir, 'a.txt' );
open( my $fh, '>', $file ) or die "Unable to write $file: $!";
print {$fh} "x\n";
close( $fh ) or die "Unable to close $file: $!";

my $out = File::Spec->catfile( $dir, 'out.txt' );
my @cmd = (
	$^X, '-Ilib', 'bin/shotgun',
	'--source', $dir, '--file', 'a.txt',
	'--target', 'FTP:hostname=127.0.0.1:port=1:username=user:password=s3cr3tpass',
);

my $status;
{
	local $SIG{ALRM} = sub { die "shotgun did not end\n" };
	alarm 60;
	$status = system( join( ' ', map { "'$_'" } @cmd ) . " >'$out' 2>&1" );
	alarm 0;
}

open( my $in, '<', $out ) or die "Unable to read $out: $!";
my $output = do { local $/; <$in> };
close( $in );

isnt( $status >> 8, 0, 'a failed run exits with a code above 0' );
like( $output, qr/CONNECT error/, 'the error is reported' );
unlike( $output, qr/s3cr3tpass/, 'the password never shows up in the output' );

done_testing;
