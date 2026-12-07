#!/usr/bin/env perl
# Perl code that runs in the middle of an XS call without a tied value: an
# object's overloaded operators stored as a cell, and a callback the caller
# passes.  Found on 2026-12-06, after 0.3503 shipped, by running the frame
# functions over frames holding such an object, and with callbacks, whose code
# empties, replaces, clears, shifts or grows the frame or a row, or dies, under
# AddressSanitizer and the 5.44.0-debug perl; fixed for 0.3504.
#
# 1. csort() with a comparator, and assign() of a HoA with a sub, pushed their
#    result through the stack pointer taken on entry.  A callback that pushes
#    enough onto perl's stack makes perl move it, so the result was written
#    into the freed old stack (AddressSanitizer: heap-use-after-free; the
#    5.44.0-debug perl aborts with "corrupted double-linked list"), and the
#    caller read whatever the new stack held in its place.
# 2. csort() by a column compared the cells it had gathered without holding
#    them, so an overloaded cell whose comparison emptied the frame, or
#    cleared the column, made the sort compare freed strings
#    (heap-use-after-free in sv_cmp_flags()).
#
# A stack moves only when perl grows it past what it already has, and then
# only if realloc() cannot grow it in place; each case grows the stack to twice
# the last one's size to make that likely.  Case 2 reads freed memory.  Against
# a plain 0.3503 build on x86-64 glibc, case 1 aborts ("corrupted
# double-linked list") and case 2 segfaults, but both depend on the allocator:
# run this file under AddressSanitizer (build with -fsanitize=address, then
# LD_PRELOAD=$(gcc -print-file-name=libasan.so)
# ASAN_OPTIONS=detect_leaks=0:allocator_may_return_null=1) to see them every
# time, as its realloc() always moves.  The cases are this module's own: R and
# pandas have no comparator that can move the interpreter's stack.

require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Test::Exception;
use Stats::LikeR qw(csort assign);

# How many elements the next stack growth pushes: doubled each time, so that
# each case grows the stack past what the one before it left.  The first is
# 2**16 (512 KB of stack on a 64-bit perl); the fifth and last, 2**20, is 8 MB.
# The whole file takes 0.1 s here, so 30 s on a smoker 300 times slower.
my $grow = 2**15;
sub grow_stack { my @g = (0) x ($grow *= 2); return scalar @g }

# 1. a callback that moves the stack
{
	my @x = (4, 2, 5, 1, 3);
	my $aoh = [map { +{ id => "r$_", x => $x[$_] } } 0 .. $#x];
	my $grown = 0;
	my $s;
	lives_ok { $s = csort($aoh, sub { grow_stack() unless $grown++; $a->{x} <=> $b->{x} }) }
		'csort AoH, comparator: a comparator that moves the stack does not crash';
	is_deeply([map { $_->{x} } @{ ref $s eq 'ARRAY' ? $s : [] }], [1 .. 5], 'csort AoH, comparator: and the result is the sorted frame');

	my $aoa = [map { ["r$_", $x[$_]] } 0 .. $#x];
	$grown = 0;
	lives_ok { $s = csort($aoa, sub { grow_stack() unless $grown++; $a->[1] <=> $b->[1] }) }
		'csort AoA, comparator: a comparator that moves the stack does not crash';
	is_deeply([map { $_->[1] } @{ ref $s eq 'ARRAY' ? $s : [] }], [1 .. 5], 'csort AoA, comparator: and the result is the sorted frame');

	my $hoa = { id => [map { "r$_" } 0 .. $#x], x => [@x] };
	$grown = 0;
	lives_ok { $s = csort($hoa, sub { grow_stack() unless $grown++; $a->{x} <=> $b->{x} }, 'hoa') }
		'csort HoA, comparator: a comparator that moves the stack does not crash';
	is_deeply(ref $s eq 'HASH' ? $s->{x} : undef, [1 .. 5], 'csort HoA, comparator: and the result is the sorted frame');

	for my $col (qw(z x)) {
		my $df = { id => [map { "r$_" } 0 .. $#x], x => [@x] };
		$grown = 0;
		lives_ok { assign($df, $col => sub { grow_stack() unless $grown++; $_->{x} * 10 }) }
			"assign HoA, sub into '$col': a sub that moves the stack does not crash";
		is_deeply($df->{$col}, [map { $_ * 10 } @x], "assign HoA, sub into '$col': and the column holds what the sub returned");
	}
}

# 2. csort() by a column holding an object whose overloads run $code once
{
	package RunsOnce;
	use overload
		'""' => sub { $_[0]->run; $_[0]{v} },
		'0+' => sub { $_[0]->run; $_[0]{v} },
		'cmp' => sub { my ($self, $other, $swap) = @_; $self->run; my $r = "$self->{v}" cmp "$other"; $swap ? -$r : $r },
		'<=>' => sub { my ($self, $other, $swap) = @_; $self->run; my $r = $self->{v} <=> $other; $swap ? -$r : $r },
		fallback => 1;
	sub new { my ($class, $v, $code) = @_; return bless { v => $v, code => $code }, $class }
	sub run { if (my $code = delete $_[0]{code}) { $code->() } }
}
{
	# strings with buffers of their own (an append un-shares a copy-on-write
	# string), so that freeing a cell frees the text the sort compares
	my @names = map { my $s = "name$_"; $s .= ''; $s } qw(d b e a c);
	my $aoh = [map { +{ id => $_, name => $names[$_] } } 0 .. $#names];
	$aoh->[2]{name} = RunsOnce->new('m', sub { @$aoh = () });
	my $s;
	lives_ok { $s = csort($aoh, 'name') } 'csort AoH by column: an overloaded cell that empties the frame does not crash';
	# the rows were sorted before they were gone, and each slot of the result
	# reads what the frame holds in that place now: nothing
	is_deeply($s, [(undef) x 5], 'csort AoH by column: and each row the frame lost reads as undef');

	my $aoa = [map { [$_, $names[$_]] } 0 .. $#names];
	$aoa->[2][1] = RunsOnce->new('m', sub { @$aoa = () });
	lives_ok { $s = csort($aoa, 1) } 'csort AoA by column: an overloaded cell that empties the frame does not crash';

	my $hoa = { id => [0 .. $#names], name => [@names] };
	my $col = $hoa->{name};
	$col->[2] = RunsOnce->new('m', sub { @$col = () });
	lives_ok { $s = csort($hoa, 'name') } 'csort HoA by column: an overloaded cell that clears its column does not crash';
	is(ref $s eq 'HASH' ? scalar @{ $s->{id} } : -1, 5, 'csort HoA by column: and every row is in the result');
}

done_testing();
