use 5.020;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use Devel::XSCover::Flow ();
use Devel::XSCover::Gcov ();

sub slurp {
    my $f = File::Spec->catfile(@_);
    open my $fh, '<', $f or die "$f: $!";
    local $/;
    return <$fh>;
}

sub arcs { [ sort { $a->[0] <=> $b->[0] || $a->[1] <=> $b->[1] } @{ $_[0]{arcs} } ] }

my $flow   = Devel::XSCover::Flow->new(dir => 't/fixtures/spike');
my $reader = Devel::XSCover::Gcov->new(dir => 't/fixtures/spike', silent => 1);
my $text   = $reader->parse(slurp(qw(t fixtures gcov gcc Spike.gcov.txt)));
my $g      = $flow->parse_dump(slurp(qw(t fixtures flow dump Spike.flow.txt)), $text);
is($g->{complete}, 0, 'the gcc 13 dump is laid out as the json, with the conditional arcs only');
is_deeply([ sort grep { !m{^/} } keys %{ $g->{files} } ], ['Spike.c', 'Spike.xs', 'include/spike.h', 'xs/more.xs'],
    'the files of the dist, ./xs/more.xs under the name gcov gives it');
my $if = $g->{files}{'Spike.xs'}{36};
is_deeply([ sort { $a <=> $b } keys %{ $if->{blocks} } ], [16, 17], 'the blocks on the if line');
is_deeply(arcs($if), [ [16, 17, 2], [16, 19, 1], [17, 18, 1], [17, 19, 1] ], 'their arcs, the uncounted ones worked out from the counted');
is($if->{count}, 3, 'the line count from the gcov text');
is_deeply([ map { $_->[2] } sort { $a->[1] <=> $b->[1] } @{ $g->{files}{'Spike.xs'}{47}{arcs} } ], [1, 1, 0, 1, 1], 'the switch arcs in destination order');

my $d = $flow->decisions($g);
is_deeply($d->{'Spike.xs'}, [
    { line => 10, arms => [1, 1] },
    { line => 36, arms => [1, 2] },
    { line => 47, arms => [1, 1, 0, 1, 1] },
    { line => 95, arms => [0, 1] },
], 'the same decisions as from the gcc 14 json and the llvm dump');
is_deeply($d->{'include/spike.h'}, [ { line => 6, arms => [1, 0] } ], 'the header inline');

my $helper = $reader->parse(slurp(qw(t fixtures gcov gcc13 helper.gcov.txt)));
my $h      = $flow->parse_dump(slurp(qw(t fixtures flow dump helper.flow.txt)), $helper);
is_deeply([ sort keys %{ $h->{files} } ], ['include/spike.h', 'src/helper.c'], 'the helper object');
is_deeply($flow->decisions($h)->{'src/helper.c'}, [ { line => 5, arms => [1, 1, 0, 1] } ], 'the helper switch');

my $notes = <<'END';
a.gcno:note:magic `gcno':version `B34*'
a.gcno:                  block 9: 9:0000
a.gcno:  01000000:  49:FUNCTION ident=7, lineno_checksum=0x1, cfg_checksum=0x2, `pick' a.c:3:5-9:1
a.gcno:    01410000:   4:BLOCKS 10 blocks
a.gcno:    01430000:  12:ARCS 1 arcs
a.gcno:                  block 0: 2:0005(tree,fall)
a.gcno:    01430000:  44:ARCS 5 arcs
a.gcno:                  block 2: 3:0000 4:0000 5:0000 6:0000
a.gcno:                  block 2: 7:0001(tree)
a.gcno:    01430000:  20:ARCS 2 arcs
a.gcno:                  block 3: 8:0004(fall) 1:0003(tree,fake)
a.gcno:    01430000:  12:ARCS 1 arcs
a.gcno:                  block 4: 8:0005(tree,fall)
a.gcno:    01430000:  12:ARCS 1 arcs
a.gcno:                  block 5: 8:0004(fall)
a.gcno:    01430000:  12:ARCS 1 arcs
a.gcno:                  block 6: 8:0004(fall)
a.gcno:    01430000:  20:ARCS 2 arcs
a.gcno:                  block 7: 8:0004(fall) 9:0000
a.gcno:    01430000:  12:ARCS 1 arcs
a.gcno:                  block 8: 9:0005(tree,fall)
a.gcno:    01430000:  12:ARCS 1 arcs
a.gcno:                  block 9: 1:0001(tree)
a.gcno:    01450000:  28:LINES
a.gcno:                  block 0:`a.c':1
a.gcno:    01450000:  28:LINES
a.gcno:                  block 2:`a.c':3, 5, 4
a.gcno:    01450000:  28:LINES
a.gcno:                  block 3:`a.c':6
a.gcno:    01450000:  28:LINES
a.gcno:                  block 4:`/src/sub/../inc//./a.h':2
a.gcno:                  block 4:`gone.h'
a.gcno:                  block 4:`../../up.h':8
a.gcno:                  block 4:`/../top.h':9
a.gcno:    01450000:  28:LINES
a.gcno:                  block 7:`a.c':7
a.gcno:    01450000:  28:LINES
a.gcno:                  block 9:`a.c':9
a.gcno:  01000000:  49:FUNCTION ident=8, lineno_checksum=0x1, cfg_checksum=0x2, `never' a.c:20:5-22:1
a.gcno:    01410000:   4:BLOCKS 5 blocks
a.gcno:    01430000:  12:ARCS 1 arcs
a.gcno:                  block 0: 2:0005(tree,fall)
a.gcno:    01430000:  20:ARCS 2 arcs
a.gcno:                  block 2: 3:0000 4:0001(tree)
a.gcno:    01430000:  12:ARCS 1 arcs
a.gcno:                  block 3: 4:0004(fall)
a.gcno:    01430000:  12:ARCS 1 arcs
a.gcno:                  block 4: 1:0000
a.gcno:    01450000:  28:LINES
a.gcno:                  block 2:`a.c':21
a.gcno:  01000000:  49:FUNCTION ident=9, lineno_checksum=0x1, cfg_checksum=0x2, `knot' a.c:30:5-32:1
a.gcno:    01410000:   4:BLOCKS 6 blocks
a.gcno:    01430000:  12:ARCS 1 arcs
a.gcno:                  block 0: 2:0005(tree,fall)
a.gcno:    01430000:  20:ARCS 2 arcs
a.gcno:                  block 2: 3:0001(tree) 4:0005(tree,fall)
a.gcno:    01430000:  12:ARCS 1 arcs
a.gcno:                  block 3: 5:0001(tree)
a.gcno:    01430000:  12:ARCS 1 arcs
a.gcno:                  block 4: 5:0005(tree,fall)
a.gcno:    01430000:  12:ARCS 1 arcs
a.gcno:                  block 5: 1:0001(tree)
a.gcno:    01450000:  28:LINES
a.gcno:                  block 2:`a.c':31
END
my $counts = <<'END';
a.gcda:data:magic `gcda':version `B34*'
a.gcda:  a1000000:   8:OBJECT_SUMMARY runs=1, sum_max=9
a.gcda:  01000000:  12:FUNCTION ident=7, lineno_checksum=0x1, cfg_checksum=0x2
a.gcda:    01a10000:  72:COUNTERS arcs 9 counts
a.gcda:                   0: 4 3 2 1 4 2 1 9 
a.gcda:                   8: 1 
a.gcda:  a note that is no counter
a.gcda:    01a30000:  16:COUNTERS time_profiler 2 counts
a.gcda:                   0: 77 78 
a.gcda:  01000000:  12:FUNCTION ident=99, lineno_checksum=0x1, cfg_checksum=0x2
a.gcda:    01a10000:   8:COUNTERS arcs 1 counts
a.gcda:                   0: 5 
END
my $files = { 'a.c' => { lines => { 3 => 20, 5 => 20, 6 => 5, 7 => 10 } }, '/src/inc/a.h' => { lines => { 2 => 3 } } };
my $s = $flow->parse_dump($notes . $counts, $files);
is_deeply([ sort keys %{ $s->{files} } ], ['../../up.h', '/../top.h', '/src/inc/a.h', 'a.c'],
    'a name with . and .. in it is the one gcov prints, a .. with nothing before it to take is kept, and a file with no line is no file');
is_deeply($s->{files}{'a.c'}{1}, { blocks => {}, arcs => [], count => undef }, 'the first block of a function is on no line');
is_deeply($s->{files}{'a.c'}{3}, { blocks => {}, arcs => [], count => 20 }, 'a line a block passes has its count and no block');
is_deeply($s->{files}{'a.c'}{4}, { blocks => {}, arcs => [], count => undef }, 'a line the gcov text does not have has no count');
is_deeply([ keys %{ $s->{files}{'a.c'}{5}{blocks} } ], [2], 'a block is on the highest of its lines, in whatever order they are listed');
is_deeply(arcs($s->{files}{'a.c'}{5}), [ [2, 3, 4], [2, 4, 3], [2, 5, 2], [2, 6, 1], [2, 7, 10] ],
    'the arcs of a list that wraps, the one without a counter being what entered less the rest');
is_deeply($s->{files}{'a.c'}{6}, { blocks => { 3 => 1 }, arcs => [], count => 5 }, 'a block whose other way out is an exceptional exit does not branch');
is_deeply(arcs($s->{files}{'a.c'}{7}), [ [7, 8, 9], [7, 9, 1] ], 'a block entered ten times leaves ten times');
is_deeply($s->{files}{'/src/inc/a.h'}{2}, { blocks => { 4 => 1 }, arcs => [], count => 3 }, 'a block in a header is on its line there');
is_deeply($s->{files}{'a.c'}{9}, { blocks => {}, arcs => [], count => undef }, 'the last block of a function is on no line, as gcov has it');
is_deeply(arcs($s->{files}{'a.c'}{21}), [ [2, 3, 0], [2, 4, 0] ], 'a function with no counters in the counter file never ran');
is_deeply(arcs($s->{files}{'a.c'}{31}), [ [2, 3, 0], [2, 4, 0] ], 'and arcs that no counter leads to are zero');

my $short = $flow->parse_dump($notes . "a.gcda:  01000000:  12:FUNCTION ident=7\na.gcda:    01a10000:  72:COUNTERS arcs 5 counts\na.gcda:                   0: 4 3 2 1 9 \n", {});
is_deeply(arcs($short->{files}{'a.c'}{5}), [ [2, 3, 4], [2, 4, 3], [2, 5, 2], [2, 6, 1], [2, 7, 0] ], 'counters that run out are zero, more leaving a block than entered it or not');
is_deeply($flow->parse_dump('', {}), { complete => 0, files => {} }, 'no text is an empty graph');

done_testing;
