#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Math::Recaman qw(recaman);

eval { require MIDI::Simple; require MIDI::Opus };
plan skip_all => "MIDI::Simple not installed" if $@;
require Math::Recaman::MIDI;

# Read the MIDI file back and return its events
sub events {
  my $data = shift;
  open(my $fh, '<', \$data) or die "Can't read MIDI from memory: $!";
  binmode($fh);
  my $opus = MIDI::Opus->new({ from_handle => $fh });
  return map { @{ $_->events_r } } $opus->tracks;
}

my $midi = Math::Recaman::MIDI->render(sequence => \&recaman, target => 10, comment => 'hello');
like($midi, qr/\AMThd/, "it's a MIDI file");

my @events = events($midi);
my @notes  = map { $_->[3] } grep { $_->[0] eq 'note_on' } @events;
is_deeply(\@notes, [0, 1, 3, 6, 2, 7, 13, 20, 12, 21], "one note per number");
ok((grep { $_->[0] eq 'text_event' && $_->[2] eq 'hello' } @events), "comment is in a text event");
ok(!(grep { $_->[0] eq 'set_tempo' } @events), "no tempo set by default");

@notes = map { $_->[3] } grep { $_->[0] eq 'note_on' } events(Math::Recaman::MIDI->render(sequence => \&recaman, target => 140));
is_deeply([ grep { $_ > 127 } @notes ], [], "notes wrap around to stay within MIDI's range");

@events = events(Math::Recaman::MIDI->render(sequence => \&recaman, target => 5, flags => { tempo => 120 }));
ok((grep { $_->[0] eq 'set_tempo' } @events), "tempo can be set");

eval { Math::Recaman::MIDI->render(sequence => \&recaman, target => 5, flags => { tempo => 'fast' }) };
like($@, qr/Invalid tempo 'fast'/, "invalid tempo is an error");
eval { Math::Recaman::MIDI->render(sequence => \&recaman, target => 5, flags => { stride => 10 }) };
like($@, qr/Unknown flag 'stride'/, "unknown flags are an error");

done_testing();
