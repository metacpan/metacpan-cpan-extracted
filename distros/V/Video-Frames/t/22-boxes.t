#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Video::Frames;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'mp4-reference.pl'));

sub box { my ($name, $body) = @_; pack('N a4', 8 + length $body, $name) . $body }
sub wide { my ($name, $body) = @_; pack('N a4 N N', 1, $name, 0, 16 + length $body) . $body }
sub last_box { my ($name, $body) = @_; pack('N a4', 0, $name) . $body }

# Each box of a run in turn, whatever its name, as the Perl reader finds
# them.
{
    my $run = box('free', '') . box('abcd', 'x' x 5) . wide('wide', 'y' x 9) . box('moov', box('trak', 'z')) . last_box('mdat', 'm' x 7);
    my @got = Video::Frames::_boxes($run);
    my $left = pop @got;
    my @want = map { ($_->[0], $_->[3], $_->[4]) } Mp4Reference::boxes($run);
    is_deeply(\@got, \@want, 'every box of a run is given: its name, its whole length and the length of its head');
    is($left, 0, 'and nothing is left when the last runs to the end');
    is_deeply([ @got[ 6, 7, 8 ] ], [ 'wide', 25, 16 ], 'a length of 1 says 64 bits follow');
    is_deeply([ @got[ 12, 13, 14 ] ], [ 'mdat', 15, 8 ], 'a length of 0 runs to the end');
}

# Where no whole box is left the walk stops, and says how much it left.
{
    my $good = box('good', 'g' x 4);
    for my $case ([ 'a box shorter than its head', pack('N a4', 7, 'shrt') . 'x' x 20, 28 ],
                  [ 'a box longer than what is left', pack('N a4', 30, 'long') . 'x' x 20, 28 ],
                  [ 'a length of 1 with fewer than 16 bytes left', pack('N a4', 1, 'wide') . 'x' x 7, 15 ],
                  [ 'a wide length shorter than its head', pack('N a4 N N', 1, 'wide', 0, 15) . 'x' x 8, 24 ],
                  [ 'a wide length longer than what is left', pack('N a4 N N', 1, 'wide', 1, 0) . 'x' x 8, 24 ],
                  [ 'seven bytes', 'x' x 7, 7 ],
                  [ 'no bytes', '', 0 ]) {
        my ($what, $bad, $left) = @$case;
        is_deeply([ Video::Frames::_boxes($good . $bad) ], [ 'good', 12, 8, $left ], "$what ends the walk, and the box before it is given");
    }
}

# The first box of a name, and the ones after it.
{
    my $run = box('trak', 'first') . box('free', '') . box('trak', 'second!') . box('trak', '');
    is_deeply([ Video::Frames::_box_child($run, 'trak') ], [ 8, 5 ], 'the first box of a name: where what it holds is, and how long');
    is_deeply([ Video::Frames::_box_child($run, 'trak', 1) ], [ 29, 7 ], 'the second, after one is skipped');
    is_deeply([ Video::Frames::_box_child($run, 'trak', 2) ], [ 44, 0 ], 'the third, which holds nothing');
    is_deeply([ Video::Frames::_box_child($run, 'trak', 3) ], [], 'and no fourth');
    is_deeply([ Video::Frames::_box_child($run, 'mdia') ], [], 'a name that is not there is not found');
    is_deeply([ Video::Frames::_box_child($run . pack('N a4', 99, 'trak'), 'trak', 3) ], [], 'nor is one in a box that lies about its length');
    my $lived = eval { Video::Frames::_box_child($run, 'tra'); 1 };
    like($@, qr/\A_box_child: a name is four bytes/, 'a name is four bytes');
}

done_testing;
