use strict;
use warnings;
use Test::More tests => 8;
use WebService::Kavel;

my $c = WebService::Kavel->new;

my $spec = $c->build_veo_prompt(
    subject      => 'Golden retriever catching bubbles in sunset park',
    aspect_ratio => '9:16',
);
ok($spec->{ok}, 'build_veo_prompt succeeds');
is($spec->{aspect_ratio}, '9:16', 'aspect_ratio preserved');
like($spec->{prompt}, qr/Golden retriever/, 'subject in prompt');
is($spec->{endpoint}, 'https://www.kavel.ai/video/veo-3-1', 'veo endpoint matches');

my $cues = $c->parse_lrc_cues("[00:04.50]Second line\n[00:01.25]First line\n");
is(scalar(@$cues), 2, 'parsed two LRC cues');
is($cues->[0]{text}, 'First line', 'cues sorted chronologically');
is($cues->[0]{time}, 1.25, 'parsed timestamp in seconds');

my $bad = $c->generate('   ');
ok(!$bad->{ok}, 'blank prompt rejected locally');
