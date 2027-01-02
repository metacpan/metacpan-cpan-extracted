use v5.36;
use Test::More;

my $class = 'PeGS::PDF';
use_ok( $class ) or BAIL_OUT( "$class did not compile" );

# https://github.com/briandfoy/pegs-pdf/issues/1
subtest 'array of arrays does not overlap' => sub {
	my $pdf = $class->new( { file => 'not_written.pdf', x => 4 * 72, y => 4 * 72 } );
	isa_ok( $pdf, $class );

	my $ref_to_AoA = [
		[ "fred",   "barney", "pebbles", "dino",   ],
		[ "homer",  "bart",   "marge",   "maggie", ],
		[ "george", "jane",   "elroy",   "judy",   ],
		];

	$pdf->make_reference( '$ref_to_AoA', $ref_to_AoA, 10, 120 );

	my @boxes = stroked_boxes( $pdf->{stream} );

	# one box for the reference, three for the outer array,
	# and four for each inner array
	is( scalar @boxes, 1 + 3 + 3 * 4, 'drew the expected number of boxes' );

	my @overlaps = overlapping_pairs( @boxes );
	is( scalar @overlaps, 0, 'no two boxes overlap' )
		or diag( map { "overlap: @{$_->[0]} and @{$_->[1]}\n" } @overlaps );
	};

subtest 'second reference points at the first drawing' => sub {
	my $pdf = $class->new( { file => 'not_written.pdf', x => 4 * 72, y => 4 * 72 } );

	my $shared = [ qw(p q r) ];
	$pdf->make_reference( '$data', [ $shared, [ qw(s t) ], $shared ], 10, 270 );

	# the reference's arrow, then one for each element of the outer array
	my @tips = arrow_tips( $pdf->{stream} );
	is( scalar @tips, 4, 'drew four arrows' );
	is( "@{$tips[3]}", "@{$tips[1]}", 'both arrows to $shared end at the same point' );
	};

done_testing();

sub arrow_tips ( $stream ) {
	my $n = qr/-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?/;
	my @tips;
	while( $stream =~ m/^($n) ($n) m\n$n $n l\n$n $n l\nh\nf$/mg ) {
		push @tips, [ $1, $2 ];
		}
	@tips;
	}

sub stroked_boxes ( $stream ) {
	my $n = qr/-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?/;
	my @boxes;
	while( $stream =~ m/^($n) ($n) ($n) ($n) re\nS$/mg ) {
		push @boxes, [ $1, $2, $3, $4 ];
		}
	@boxes;
	}

sub overlapping_pairs ( @boxes ) {
	my $epsilon = 0.01;
	my @overlaps;

	foreach my $i ( 0 .. $#boxes ) {
		foreach my $j ( $i + 1 .. $#boxes ) {
			my( $ax, $ay, $aw, $ah ) = $boxes[$i]->@*;
			my( $bx, $by, $bw, $bh ) = $boxes[$j]->@*;

			my $x_overlap = min( $ax + $aw, $bx + $bw ) - max( $ax, $bx );
			my $y_overlap = min( $ay + $ah, $by + $bh ) - max( $ay, $by );

			push @overlaps, [ $boxes[$i], $boxes[$j] ]
				if $x_overlap > $epsilon and $y_overlap > $epsilon;
			}
		}

	@overlaps;
	}

sub min ( $a, $b ) { $a < $b ? $a : $b }
sub max ( $a, $b ) { $a > $b ? $a : $b }
