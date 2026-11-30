use strict;
use warnings;

use Test::Most;

use Music::NWC2MusicXML::Parser;
use Music::NWC2MusicXML::MusicXML;

sub convert {
	my @records = @_;
	my $text = join "\n", '!NoteWorthyComposer(2.751)', '|AddStaff|Name:"S"',
		'|Clef|Type:Treble', '|TimeSig|Signature:4/4', @records,
		'!NoteWorthyComposer-End';
	my $score = Music::NWC2MusicXML::Parser->new->parse($text);
	return ($score, Music::NWC2MusicXML::MusicXML->new->generate($score));
}

# One string per timed element: "voice:step:duration", "<n" backup, ">n" forward.
sub timeline {
	my ($measure) = @_;
	my @out;
	while ($measure =~ m{<(note|backup|forward)>(.*?)</\1>}gs) {
		my ($kind, $body) = ($1, $2);
		my ($duration) = $body =~ m{<duration>(\d+)};
		my ($voice)    = $body =~ m{<voice>(\d+)};
		my ($step)     = $body =~ m{<step>(\w)};
		push @out, $kind eq 'backup'  ? "<$duration"
		         : $kind eq 'forward' ? ">$duration"
		         : join ':', $voice, $step // 'rest', $duration;
	}
	return \@out;
}

sub measures {
	my ($xml) = @_;
	return $xml =~ m{<measure .*?</measure>}gs;
}

subtest 'split chord keeps both voices' => sub {
	my ($score, $xml) = convert(
		'|Chord|Dur:4th|Pos:-4|Opts:Stem=Down|Dur2:Half|Pos2:0,2',
		'|Note|Dur:4th|Pos:-3|Opts:Stem=Down',
		'|Note|Dur:Half|Pos:-2',
	);
	my $v2 = $score->staves->[0]->events->[0]->data->{voice2};
	is_deeply $v2->{nwc_positions}, [ 0, 2 ], 'Pos2 parsed';
	is_deeply $v2->{duration}, [ 2, 1 ], 'Dur2 parsed';
	is_deeply timeline($xml),
		[ qw(1:E:1 1:F:1 1:G:2 <4 2:B:2 2:D:2 >2) ],
		'second voice starts with the first note of the split chord';
	like $xml, qr{<stem>down</stem>}, 'first voice stem';
	like $xml, qr{<stem>up</stem>},   'second voice stem is opposite';
};

subtest 'second voice later in the bar, twice' => sub {
	my (undef, $xml) = convert(
		'|Note|Dur:4th|Pos:0',
		'|Chord|Dur:4th|Pos:-4|Dur2:4th|Pos2:0',
		'|Note|Dur:4th|Pos:0',
		'|Chord|Dur:4th|Pos:-4|Dur2:4th|Pos2:0',
		'|Bar',
		'|Note|Dur:Whole|Pos:0',
	);
	my @bar = measures($xml);
	is_deeply timeline($bar[0]),
		[ qw(1:B:1 1:E:1 1:B:1 1:E:1 <4 >1 2:B:1 >1 2:B:1) ], 'gaps filled';
	unlike $bar[1], qr{<backup>|<stem>}, 'other bars are unaffected';
};

subtest 'overlapping long notes take another voice' => sub {
	my (undef, $xml) = convert(
		'|Chord|Dur:4th|Pos:-4|Dur2:Whole|Pos2:4',
		'|Chord|Dur:4th|Pos:-4|Dur2:Half|Pos2:0',
		'|Note|Dur:Half|Pos:-4',
	);
	is_deeply timeline($xml),
		[ qw(1:E:1 1:E:1 1:E:2 <4 2:F:4 <4 >1 3:B:2 >1) ], 'voices 2 and 3';
};

subtest 'RestChord is a rest over a second voice' => sub {
	my ($score, $xml) = convert(
		'|RestChord|Dur:Half|Opts:Stem=Up|Dur2:Whole|Pos2:-4',
		'|Note|Dur:Half|Pos:0|Opts:Stem=Up',
	);
	is $score->staves->[0]->events->[0]->type, 'Rest', 'parsed as a rest';
	is_deeply timeline($xml), [ qw(1:rest:2 1:B:2 <4 2:E:4) ], 'both voices';
	like $xml, qr{<stem>down</stem>}, 'second voice stem';
};

subtest 'second-voice tie skips notes it overlaps' => sub {
	my (undef, $xml) = convert(
		'|Chord|Dur:4th|Pos:-4|Dur2:Half|Pos2:0^',
		'|Note|Dur:4th|Pos:0',
		'|Note|Dur:Half|Pos:0',
	);
	my @notes = $xml =~ m{<note>.*?</note>}gs;
	unlike $notes[1], qr{<tie }, 'overlapped note is not tied';
	like $notes[2], qr{<tie type="stop"/>}, 'following note ends the tie';
	like $notes[3], qr{<tie type="start"/>.*<voice>2</voice>}s, 'long note starts it';
};

# "voice:step" followed by each slur on that note, e.g. "2:B start1".
sub slurs {
	my ($xml) = @_;
	my @out;
	for my $note ($xml =~ m{<note>.*?</note>}gs) {
		my @marks = $note =~ m{<slur number="(\d)" type="(\w+)"/>}g;
		next unless @marks;
		my ($voice) = $note =~ m{<voice>(\d+)};
		my ($step)  = $note =~ m{<step>(\w)};
		my $text = "$voice:$step";
		while (my ($number, $type) = splice @marks, 0, 2) {
			$text .= " $type$number";
		}
		push @out, $text;
	}
	return \@out;
}

subtest 'second-voice slur ends in the second voice' => sub {
	my (undef, $xml) = convert(
		'|Chord|Dur:4th|Pos:-4|Dur2:4th,Slur|Pos2:0',
		'|Chord|Dur:4th|Pos:-4|Dur2:4th|Pos2:1',
	);
	is_deeply slurs($xml), [ '2:B start1', '2:C stop1' ], 'start and stop';
};

subtest 'second-voice slur lands on a note after the long note' => sub {
	my (undef, $xml) = convert(
		'|Chord|Dur:4th|Pos:-4|Dur2:Half,Slur|Pos2:0',
		'|Note|Dur:4th|Pos:-3',
		'|Chord|Dur:Half|Pos:1,3',
	);
	is_deeply slurs($xml), [ '1:C stop1', '2:B start1' ],
		'overlapped note is skipped and the next one ends the arc';
	my @notes = $xml =~ m{<note>.*?</note>}gs;
	like $notes[2], qr{<step>C</step>.*<slur number="1" type="stop"/>}s,
		'on the first note of the landing chord only';
};

subtest 'slurs in both voices at once' => sub {
	my (undef, $xml) = convert(
		'|Chord|Dur:4th,Slur|Pos:-4|Dur2:Half,Slur|Pos2:0',
		'|Note|Dur:4th|Pos:-3',
		'|Note|Dur:Half|Pos:1',
	);
	is_deeply slurs($xml),
		[ '1:E start2', '1:F stop2', '1:C stop1', '2:B start1' ],
		'distinct numbers';
};

subtest 'RestChord second voice can be slurred, to the end of the staff' => sub {
	my (undef, $xml) = convert(
		'|RestChord|Dur:4th|Dur2:4th,Slur|Pos2:0',
		'|Rest|Dur:4th',
	);
	is_deeply slurs($xml), [ '2:B stop1 start1' ],
		'unterminated arc is closed as in the first voice';
};

subtest 'divisions cover the second voice' => sub {
	my (undef, $xml) = convert(
		'|Chord|Dur:4th|Pos:-4|Dur2:8th,Dotted|Pos2:0',
	);
	like $xml, qr{<divisions>4</divisions>}, 'sixteenth resolution';
	is_deeply timeline($xml), [ qw(1:E:4 <4 2:B:3 >1) ], 'ticks';
};

done_testing;
