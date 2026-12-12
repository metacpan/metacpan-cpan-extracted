#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use File::Temp qw(tempfile tempdir);
use Symbol qw(gensym);

use lib 'lib';
use Developer::Dashboard::GoRoutine qw(go wait_all channel);

{
    package Local::GoRoutine::FalsePrintHandle;

    # TIEHANDLE creates a harmless tied handle for failure testing.
    # Input: class name; output: a tied-handle object.
    sub TIEHANDLE {
        my ($class) = @_;
        return bless {}, $class;
    }

    # PRINT deliberately reports a failed write without emitting a warning.
    # Input: tied-handle object and print arguments; output: false status.
    sub PRINT {
        return 0;
    }
}

package main;

# R646 re-pin: the 0.12 engine had one interpreter, so a handle
# shared with share() WAS the plain handle inside a routine. The
# threaded engine gives every routine its own interpreter: a
# handle does not cross, and neither do shared variables. What
# survives of this file's subject is the operations census - each
# filehandle operation's return value and position handling -
# re-pinned in the only shape the contract allows: ONE routine
# opens the file in its own interpreter, performs the whole
# sequence, and reports each outcome on a named channel; the main
# thread checks the outcomes and the file's final contents.

my ( undef, $path ) = tempfile( UNLINK => 1 );
channel( slot => 't253-results', 64 );

go sub {
    open my $handle, '+>', $path or die "Could not open '$path': $!";
    binmode $handle or die "Could not set the temporary handle to raw mode: $!";
    channel( send => 't253-results', 'untied=' . ( defined tied(*$handle) ? 0 : 1 ) );

    print $handle "first\n" or die "print failed: $!";
    printf $handle "%s:%d\n", 'second', 2 or die "printf failed: $!";

    seek $handle, 0, 0 or die "seek failed: $!";
    my $line = readline $handle;
    channel( send => 't253-results', "line=$line" );

    my @rest = readline $handle;
    channel( send => 't253-results', 'rest=' . join( '|', @rest ) );

    seek $handle, 0, 0 or die "seek failed: $!";
    channel( send => 't253-results', 'char=' . getc $handle );

    seek $handle, 0, 0 or die "seek failed: $!";
    my $buffer = '';
    my $read_count = read $handle, $buffer, 3;
    channel( send => 't253-results', "read=$read_count:$buffer" );

    seek $handle, 0, 0 or die "seek failed: $!";
    my $scalar_buffer = '';
    my $scalar_read = read $handle, $scalar_buffer, 2;
    channel( send => 't253-results', "scalar_read=$scalar_read" );

    my $binmode_layered = binmode $handle, ':raw';
    my $binmode_plain   = binmode $handle;
    channel( send => 't253-results',
        'binmode=' . ( $binmode_layered ? 1 : 0 ) . ( $binmode_plain ? 1 : 0 ) );

    seek $handle, 2, 0 or die "seek failed: $!";
    channel( send => 't253-results', 'tell=' . tell $handle );

    channel( send => 't253-results',
        'fileno=' . ( defined fileno $handle ? 1 : 0 ) );

    seek $handle, 15, 0 or die "seek failed: $!";
    channel( send => 't253-results', 'eof=' . ( eof $handle ? 1 : 0 ) );

    seek $handle, 2, 0 or die "seek failed: $!";
    my $write_offset  = syswrite $handle, '--tag', 3, 2;
    my $write_default = syswrite $handle, 'X', 1;
    my $closed        = close $handle;
    channel( send => 't253-results',
        "write=$write_offset:$write_default:" . ( $closed ? 1 : 0 ) );

    my $failed_handle = gensym();
    tie *{$failed_handle}, 'Local::GoRoutine::FalsePrintHandle'
      or die 'Could not create the tied test handle';
    my $declined = print {$failed_handle} 'x';
    channel( send => 't253-results', 'declined=' . ( $declined ? 0 : 1 ) );
    untie *{$failed_handle};
    exit;
};
wait_all();

my %result;
while ( my $line = channel( receive => 't253-results' ) ) {
    $result{$1} = $2 if $line =~ /^([a-z_]+)=(.*)$/s;
    last if exists $result{declined};
}

ok $result{untied}, 'a routine-local filehandle is an ordinary untied Perl filehandle';
is $result{line}, "first\n", 'READLINE from a routine returns one line';
is $result{rest}, "second:2\n", 'READLINE in list context returns the remaining lines';
is $result{char}, 'f', 'GETC from a routine returns one character';
is $result{read}, '3:fir', 'READ from a routine reports the byte count and populates the buffer';
is $result{scalar_read}, 2, 'scalar-context READ reports only the byte count';
is $result{binmode}, '11', 'BINMODE accepts an explicit layer and preserves defaults without one';
is $result{tell}, 2, 'TELL returns the current file position';
ok $result{fileno}, 'FILENO exposes the underlying descriptor';
ok $result{eof}, 'EOF reports the consumed file end';
is $result{write}, '3:1:1', 'WRITE applies length and offset, defaults an omitted offset, CLOSE returns its result';
ok $result{declined}, 'print returns false when the handle declines the write';

open my $verify, '<:raw', $path or die "Could not reopen '$path': $!";
my $contents = do { local $/; <$verify> };
close $verify or die "Could not close '$path': $!";
is $contents, "fitagXsecond:2\n",
    'routine writes land in the file at the intended byte range';

done_testing;

__END__

=head1 NAME

t/253-goroutine-handle-dispatch-coverage.t - test filehandle use from a routine

=head1 PURPOSE

Tests that the ordinary filehandle operations (print, printf, seek,
readline, getc, read, binmode, tell, fileno, eof, syswrite, close)
keep their return values and position handling when performed
inside a C<go> routine, and that the routine's writes land in the
file at the intended byte range.

=head1 WHY IT EXISTS

Under the 0.12 single-interpreter engine this file pinned handles
shared across routines through C<share>. The threaded engine gives
every routine its own interpreter, so handles and variables do
not cross; results travel on named channels instead. The
operations census is the coverage that mattered, and it is kept
in full in the new shape.

=head1 WHEN TO USE

Run this test when changing routine-local handle operations,
byte-count behavior, or position handling:

    d2 docker compose exec dev prove -lv t/253-goroutine-handle-dispatch-coverage.t

=head1 HOW TO USE

The test has one routine open a temporary raw file in its own
interpreter, perform each operation, and report the outcomes on a
named channel; the main thread checks the outcomes and reopens
the file to verify its final contents.

=head1 WHAT USES IT

The repository test suite and four-metric coverage gate use this
test to verify filehandle behavior inside Developer::Dashboard
routines.

=head1 EXAMPLES

The test exercises C<print>, C<printf>, line reads, C<getc>,
C<read>, C<syswrite>, C<seek>, C<tell>, C<eof>, C<fileno>,
C<binmode>, and C<close> from inside a routine, plus a tied
handle that declines the print so the routine sees a false
return without a warning.

=cut
