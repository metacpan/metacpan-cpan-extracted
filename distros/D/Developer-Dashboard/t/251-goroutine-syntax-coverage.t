#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;

use lib 'lib';
use Developer::Dashboard::GoRoutine;

# R646 re-pin (t/251 joins the list after Robin's share parser
# removal at 0fc125e78): the share-rewrite pins are gone with the
# machinery they pinned - _rewrite_share_at, _rewrite_open_share_at
# and _share_many no longer exist. Three helper pins also come out
# on the same ground: _statement_end, _variable_refs and _refs_expr
# have no callers left in the module (measured - their only
# consumers were the share rewrites), so pinning them would keep
# dead code alive for coverage's sake. The recommendation to
# Robin, reported with this re-pin, is to delete those three
# functions. _skip_ws and _matching_delim stay pinned: the live
# go rewrite calls both.

is( Developer::Dashboard::GoRoutine::_skip_ws("  \n x", 0), 4, 'whitespace skipper advances to code' );
is( Developer::Dashboard::GoRoutine::_skip_ws('x', 0), 0, 'whitespace skipper leaves code position unchanged' );
is( Developer::Dashboard::GoRoutine::_matching_delim('({[x]})', 0), 6, 'delimiter matcher handles nested delimiters' );
ok( !defined Developer::Dashboard::GoRoutine::_matching_delim('plain', 0), 'delimiter matcher rejects a non-opening character' );
ok( !defined Developer::Dashboard::GoRoutine::_matching_delim('(missing', 0), 'delimiter matcher reports unterminated input' );
ok( !defined Developer::Dashboard::GoRoutine::_matching_delim('([)]', 0), 'delimiter matcher rejects mismatched nesting' );
my @named = Developer::Dashboard::GoRoutine::_rewrite_go_at('go do_work(1, nested(2));', 0);
like( $named[1], qr/_go_call\(\\&do_work, 1, nested\(2\)\)/,
    'named go-call syntax preserves nested argument expressions' );
ok( !defined scalar Developer::Dashboard::GoRoutine::_rewrite_go_at('go sub { 1 };', 0),
    'anonymous go block remains on the native go call path' );
ok( !defined scalar Developer::Dashboard::GoRoutine::_rewrite_go_at('go do_work', 0),
    'named go call without parentheses remains unchanged' );
ok( !defined scalar Developer::Dashboard::GoRoutine::_rewrite_go_at('go 9work();', 0),
    'named go syntax rejects a non-identifier target without rewriting it' );
my @empty_named = Developer::Dashboard::GoRoutine::_rewrite_go_at('go do_work();', 0);
is( $empty_named[1], 'Developer::Dashboard::GoRoutine::_go_call(\\&do_work)',
    'named go call with empty arguments emits no argument separator' );
my @subroutine_named = Developer::Dashboard::GoRoutine::_rewrite_go_at('go subroutine(1);', 0);
like( $subroutine_named[1], qr/_go_call\(\\&subroutine, 1\)/,
    'named worker beginning with sub is not mistaken for an anonymous sub block' );
my $bad_call = eval { Developer::Dashboard::GoRoutine::_rewrite_go_at('go do_work(1', 0); 1 };
ok( !$bad_call, 'named go-call rejects an unterminated argument list' );
like( $@, qr/unterminated go/, 'unterminated go-call has a clear error' );

my $rewritten = Developer::Dashboard::GoRoutine::_rewrite_user_syntax('go do_work(1); share $one, @two;');
like( $rewritten, qr/_go_call/, 'user syntax rewrite transforms named go calls' );
like( $rewritten, qr/share \$one, \@two;/,
    'user syntax rewrite leaves share text untouched (the surface is eliminated)' );
unlike( $rewritten, qr/_share_many/, 'no share registration is emitted any more' );

{
    no warnings 'redefine';
    local *Developer::Dashboard::GoRoutine::go = sub { $_[0] };
    my $called = 0;
    my $worker = Developer::Dashboard::GoRoutine::_go_call( sub { $called += $_[0] }, 3 );
    is( ref($worker), 'CODE', 'named-call helper delegates worker creation to go' );
    $worker->();
    is( $called, 3, 'named-call helper preserves evaluated arguments' );
}
my $bad_target = eval { Developer::Dashboard::GoRoutine::_go_call('not-code'); 1 };
ok( !$bad_target, 'named-call helper rejects non-code target' );
like( $@, qr/target is not a CODE reference/, 'named-call target failure is explicit' );

done_testing;

__END__

=head1 NAME

t/251-goroutine-syntax-coverage.t - verify GoRoutine syntax rewriting without workers

=head1 PURPOSE

Exercises the GoRoutine lexer helpers, the named worker-call transformer, and
argument validation without starting any worker. The sharing declaration
transformer was removed with the share surface (R646); the syntax layer now
leaves share text untouched, and this file pins that.

=head1 WHY IT EXISTS

The parser is part of the public source syntax and has many failure branches.
Keeping those branches in a deterministic, thread-free test allows the ordinary
coverage gate to measure them without instrumenting Perl ithreads.

=head1 WHEN TO USE

Run this test when changing GoRoutine syntax, declaration rewriting, or named
worker calls:

    d2 docker compose exec dev prove -lv t/251-goroutine-syntax-coverage.t

=head1 HOW TO USE

The test loads the production GoRoutine module, calls its parser helpers with
valid and malformed source fragments, and replaces only the worker launcher
for the named-call delegation check.

=head1 WHAT USES IT

The repository test suite and four-metric coverage gate use this file to cover
the Perl source transformer independently from native-thread integration tests.

=head1 EXAMPLES

The test verifies nested delimiter matching and named calls such as
C<go work(1, 2)>, and checks that incomplete named calls produce the
documented result instead of being partially rewritten. It also pins
the eliminated share surface at the syntax layer: share text passes
through the user-syntax rewrite untouched.

Additional examples covered by this test include:

    go do_work();             # rewritten with no empty-argument separator
    go subroutine(1);         # named worker, not an anonymous C<sub> block
    go 9work();               # left unchanged: target is not an identifier
    share $one, @two;         # left unchanged: the share surface is gone

=cut
