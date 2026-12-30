#!/usr/bin/perl
# CSV both ways, the guard against spreadsheet formulas, and lckeys, which the
# options go through
use strict;
use warnings;
use Test::More;
use Vertigan::Encode qw(:all);
use Vertigan::Logging qw(log_defaults);
my @got;
log_defaults(to => sub { push @got, "$_[0]: $_[1]" });

is(scalar encode('csv', 'a', 'b,c', 'say "hi"', undef, ''), 'a,"b,c","say ""hi""",,', 'a line');
is_deeply([ encode('csv', 'a', 'b,c') ], [ 'a', '"b,c"' ], 'the fields, in list context');
my @split = (
	[ 'one,two,three',                     [ qw(one two three) ],                      'plain' ],
	[ q{one,"two,three",four},             [ 'one', 'two,three', 'four' ],             'a comma in quotes' ],
	[ q{name,'90s music,O'Brien},          [ 'name', q{'90s music}, q{O'Brien} ],      'single quotes are ordinary' ],
	[ q{one,  "two,three",four},           [ 'one', 'two,three', 'four' ],             'white space before a quote goes' ],
	[ q{ one , two},                       [ ' one ', ' two' ],                        '  ...and other white space stays' ],
	[ q{one,"she said ""hello""",three},   [ 'one', 'she said "hello"', 'three' ],     'doubled quotes' ],
	[ q{one,"she said \"hello\"",three},   [ 'one', 'she said "hello"', 'three' ],     'quotes with a backslash' ],
	[ q{C:\dir,a\\b},                      [ 'C:\dir', 'a\\b' ],                       'other backslashes are ordinary' ],
	[ q{a"b,"c"d},                         [ 'a"b', 'cd' ],                            'quotes in odd places' ],
	[ '',                                  [ '' ],                                     'an empty line' ],
	[ ',,',                                [ '', '', '' ],                             'empty fields' ],
	[ "a,b\r\n",                           [ 'a', 'b' ],                               'the line ending goes' ],
	[ "caf\x{e9},\"\x{263a}\"",            [ "caf\x{e9}", "\x{263a}" ],                'text' ],
);
is_deeply({ map { $_->[2] => [ split_csv($_->[0]) ] } @split }, { map { $_->[2] => $_->[1] } @split }, 'split_csv');
is_deeply([ decode('csv', q{a,"b,c"}) ], [ 'a', 'b,c' ], 'decode csv is the same');
is_deeply([ split_csv(undef) ], [ '' ], '  ...undef is an empty line');
my @hard = ("a\nb", ' x', '"', '""', ',', "\r\n", "tab\t", '', '0', "it's", '\\');
is_deeply([ split_csv(scalar encode('csv', @hard)) ], \@hard, 'awkward fields survive both ways');
is_deeply(\@got, [], 'nothing was reported');
is_deeply([ split_csv('a,"b,c') ], [ 'a', 'b,c' ], 'an unterminated quote gives the fields');
is_deeply(\@got, [ 'warning: split_csv: unterminated quote; returning the fields read so far' ], '  ...with one warning, without the line');

# { safe => 1 }
is(scalar encode('csv', 'Acme', '=HYPERLINK("http://x")', { safe => 1 }), q{Acme,"'=HYPERLINK(""http://x"")"}, 'safe: the example in the POD');
is_deeply([ encode('csv', '=1', '+x', '-x', '@x', "\tx", "\rx", '-5+1', '--1', { SAFE => 1 }) ],
          [ q{'=1}, q{'+x}, q{'-x}, q{'@x}, "'\tx", qq{"'\rx"}, q{'-5+1}, q{'--1} ], '  ...every character that starts a formula');
is(scalar encode('csv', '-5', '+61412345678', '1.5', 'a=b', ' =1', undef, { safe => 1 }), '-5,+61412345678,1.5,a=b, =1,', '  ...and what is not one');
is(scalar encode('csv', '=1', { safe => 0 }), '=1', '  ...off');

# lckeys
my %h = (Name => 'Alice', AGE => 30, "\x{df}" => 1);
is_deeply([ { lckeys(%h) }, scalar lckeys(\%h) ], [ ({ name => 'Alice', age => 30, ss => 1 }) x 2 ], 'lckeys of a list or a reference, folded');
is_deeply([ sort keys %h ], [ 'AGE', 'Name', "\x{df}" ], '  ...which is unchanged');
is_deeply([ map { my %x = map { $_ => $_ } qw(kEY KEY key Key), $_; scalar(lckeys(\%x))->{key} } 1 .. 10 ], [ ('key') x 10 ], 'of keys that differ only in case, the last in order wins');
done_testing;
