#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use File::Temp ();
use Rocket::Touchdown::Flight;
use Rocket::Touchdown::Record;
use Rocket::Touchdown::Session;

my $R = 'Rocket::Touchdown::Record';
my $dir = File::Temp::tempdir(CLEANUP => 1);

my $flight = Rocket::Touchdown::Flight->new(seed => 77, wind => '9.50', lean => -2);
$flight->frames(100);
$flight->input(wind => 15)->input(kick => -20);
$flight->frames(200);
$flight->input(gusts => 0.75);
$flight->fly;
my $record = $flight->record;

subtest 'what is kept' => sub {
    is($record->engine, Rocket::Touchdown::engine_version(), 'the engine');
    is($record->seed, 77, 'the seed');
    is_deeply($record->start, { wind => '9.5', lean => '-2' }, 'what was given of the start, and no more');
    is_deeply([ $record->inputs ], [ [ 100, 'wind', '15' ], [ 100, 'kick', '-20' ], [ 300, 'gusts', '0.75' ] ], 'what was put in');
    is($record->frames, $flight->frame, 'how long it was');
    is($record->outcome, $flight->outcome, 'how it ended');
    is($record->hash, $flight->hash, 'its fingerprint');
    cmp_ok(scalar(() = $record->checks), '>=', 2, 'and those on the way');
};

subtest 'as text and back' => sub {
    my $text = $record->text;
    like($text, qr/\Arocket-touchdown 1\nengine 1\nseed 77\nstart lean -2\nstart wind 9\.5\ninput 100 wind 15\n/, 'it is text');
    my $again = $R->parse($text);
    is($again->text, $text, 'and the same text from it');
    is($R->parse($text =~ s/\n/\r\n/gr)->text, $text, 'whatever ends its lines');
    is_deeply([ $again->verify ], [ 1, $flight->outcome ], 'and it is the same flight');
    my $replay = $again->replay;
    is($replay->hash, $flight->hash, 'to the last bit');
    is_deeply([ $replay->log ], [ $flight->log ], 'with the same log');
    is_deeply([ $replay->checks ], [ $flight->checks ], 'and the same checks');
    my $empty = Rocket::Touchdown::Flight->new->record;
    is($R->parse($empty->text)->replay->frame, 0, 'a flight not begun is a record too');
};

subtest 'as a file and back' => sub {
    my $file = "$dir/one.flight";
    is($record->save($file), $record, 'saved');
    is($R->load($file)->text, $record->text, 'and loaded');
    ok(!eval { $record->save("$dir/no/where"); 1 }, 'there has to be somewhere to save it');
    like($@, qr/cannot write \S+where: /, 'and it says so');
    ok(!eval { $R->load("$dir/none"); 1 }, 'and something to load');
    like($@, qr/cannot read \S+none: /, 'and it says so');
    open my $fh, '>', "$dir/bad" or die $!;
    print {$fh} "a poem\n";
    close $fh;
    ok(!eval { $R->load("$dir/bad"); 1 }, 'and it has to be a flight');
    like($@, qr/bad: line 1: this is not a flight at /, 'and it says which file and line');
  SKIP: {
        skip 'there is no /dev/full', 2 unless -w '/dev/full';
        ok(!eval { $record->save('/dev/full'); 1 }, 'a disk that is full is noticed');
        like($@, qr/cannot write/, 'and it says so');
    }
};

subtest 'as a link and back' => sub {
    my $link = $record->link;
    like($link, qr/\A[A-Za-z0-9~_.-]+\z/, 'nothing in it means anything in a URL');
    my $again = $R->from_link($link);
    is($again->link, $link, 'and the same link from it');
    is_deeply([ $again->verify ], [ 1, $flight->outcome ], 'and it is the same flight');
    my $plain = Rocket::Touchdown::Flight->new(seed => 3)->record;
    is($R->from_link($plain->link)->text, $plain->text, 'with nothing given and nothing put in');
    for my $bad (undef, '', 'x', '1~1~1', $link . '~', 'z' . $link, $link =~ s/wind/w nd/r, $link =~ s/100wind/windy/r, $link =~ s/\d+[a-z]+~[0-9a-f]+\z/x~y/r) {
        ok(!eval { $R->from_link($bad); 1 }, 'not ' . ($bad // 'undef'));
        like($@, qr/this is not a link to a flight/, 'and it says so');
    }
};

subtest 'what is wrong with it' => sub {
    my $text = $record->text;
    my $wrong = sub {
        my ($name, $like, $bad) = @_;
        ok(!eval { $R->parse($bad); 1 }, $name);
        like($@, $like, "$like");
    };
    $wrong->('nothing', qr/line 1: this is not a flight/, undef);
    $wrong->('a later format', qr/line 1: format 2 is newer/, $text =~ s/down 1/down 2/r);
    $wrong->('nonsense', qr/line 3: this is not understood/, $text =~ s/seed 77/seeds 77/r);
    $wrong->('a number that is none', qr/line 4: this is not understood/, $text =~ s/lean -2/lean --2/r);
    $wrong->('two seeds', qr/line 4: a second seed/, $text =~ s/(seed 77\n)/$1$1/r);
    $wrong->('two starts', qr/line 5: a second lean/, $text =~ s/(start lean -2\n)/$1$1/r);
    $wrong->('more after the end', qr/line \d+: there is something after the end/, $text . "seed 3\n");
    $wrong->('no engine', qr/the record has no engine/, $text =~ s/engine 1\n//r);
    $wrong->('no seed', qr/the record has no seed/, $text =~ s/seed 77\n//r);
    $wrong->('no end', qr/the record has no hash/, $text =~ s/end.*//sr);
    $wrong->('inputs in the wrong order', qr/input at frame 99 is out of order/, $text =~ s/input 300/input 99/r);
    $wrong->('an input after the end', qr/input at frame 9999 is after the end/, $text =~ s/input 300/input 9999/r);
    ok($R->parse($text =~ s/\n/\n\n/gr), 'an empty line is nothing wrong');
};

subtest 'what is not understood' => sub {
    my $text = $record->text;
    for my $bad ([ 'a number with a tail', $text =~ s/wind 9\.5/wind 9x5/r ], [ 'or a point and no more', $text =~ s/wind 9\.5/wind 9./r ],
                 [ 'or no figure', $text =~ s/wind 9\.5/wind -/r ], [ 'a long seed', $text =~ s/seed 77/seed 1234567890123456789/r ],
                 [ 'a long number', $text =~ s/wind 9\.5/wind 0.00000000000000000000000001/r ],
                 [ 'more than there is', $text =~ s/(input 100 wind 15)/$1 16/r ], [ 'and more', $text =~ s/(input 100 wind 15)/$1 16 17/r ],
                 [ 'less', $text =~ s/input 100 wind 15/input 100 wind/r ], [ 'a long frame', $text =~ s/input 100 wind/input 1234567890 wind/r ],
                 [ 'a check of nothing', $text =~ s/check 320/check many/r ], [ 'a hash that is not', $text =~ s/check 320 ./check 320 g/r ],
                 [ 'a short one', $text =~ s/check 320 ./check 320 /r ], [ 'an end of nothing', $text =~ s/end \d+/end soon/r ],
                 [ 'or with another hash', $text =~ s/(end \d+ \w+ )./$1g/r ], [ 'or a long word', $text =~ s/(end \d+ )\w+/$1averyveryverylongoutcome/r ],
                 [ 'a long name', $text =~ s/start wind/start averyveryverylongname/r ], [ 'a long input', $text =~ s/input 100 wind/input 100 averyveryverylongname/r ],
                 [ 'a word that is not', $text =~ s/start wind/start Wind/r ], [ 'engine nine', $text =~ s/engine 1/engine nine/r ],
                 [ 'something else', "$text" =~ s/seed 77/seed 77\ncolour red/r ], [ 'too much', $text =~ s/(start wind)/join('', map { "start a" . ('a' x ($_ % 9)) . ('b' x int($_ \/ 9)) . " 1\n" } 1 .. 33) . $1/er ]) {
        ok(!eval { $R->parse($bad->[1]); 1 }, $bad->[0]);
        like($@, qr/^line \d+: this is not understood /, 'and it says where');
    }
    for my $bad ('rocket-touchdown', 'rocket-touchdown x', "rocket-touchdown 1 2", '') {
        ok(!eval { $R->parse("$bad\n"); 1 }, "not '$bad'");
        like($@, qr/^line 1: this is not a flight /, 'which is none');
    }
    my $link = $record->link;
    for my $bad ($link =~ s/~/\n/r, "$link\n", $link =~ s/~lean/~/r, $link =~ s/~77~/~77_Glider~/r, $link =~ s/100wind/wind/r) {
        ok(!eval { $R->from_link($bad); 1 }, 'nor a link that is not one');
    }
    for my $sail ($record->text =~ s/input 100 wind/input 100 sail/r) {
        my $odd = $R->parse($sail);
        is_deeply([ $odd->verify ], [ 0, 'there is no sail to set' ], 'what may be put in is found out by flying it');
        ok(!eval { $odd->replay; 1 }, 'to the end');
        my $s = Rocket::Touchdown::Session->new(record => $odd);
        ok(!eval { 1 while $s->advance; 1 }, 'or a frame at a time');
        like($@, qr/there is no sail to set/, 'and it says so');
    }
    my $other = $R->parse($record->text =~ s/engine 1/engine 7/r);
    ok(!eval { Rocket::Touchdown::Session->new(record => $other); 1 }, 'one of another engine is not watched');
    ok(!eval { $other->begin; 1 }, 'nor begun');
    is($record->begin->frame, 0, 'which is before the first frame');
    is_deeply([ $record->compare($record->replay) ], [ 1, $record->outcome ], 'a flight can be compared');
    is($R->of($flight)->text, $record->text, 'and a record had of one');
    is($R->CLONE_SKIP, 1, 'which no thread has a copy of');
    is(Rocket::Touchdown::Session->CLONE_SKIP, 1, 'nor of a session');
};

subtest 'what is another flight' => sub {
    my $text = $record->text;
    my $other = sub {
        my ($name, $like, $bad) = @_;
        my ($same, $says) = $R->parse($bad)->verify;
        ok(!$same, $name);
        like($says, $like, "$says");
    };
    $other->('another seed', qr/another flight by frame 320/, $text =~ s/seed 77/seed 78/r);
    $other->('another wind', qr/another flight by frame 320/, $text =~ s/wind 15/wind 15.000001/r);
    $other->('a late input changed', qr/another flight by frame 320/, $text =~ s/300 gusts 0\.75/330 gusts 0.75/r);
    $other->('a check changed', qr/another flight by frame 320/, $text =~ s/check 320 ./check 320 0/r) if $text !~ m/check 320 0/;
    $other->('the end changed', qr/another flight by frame \d+/, $text =~ s/(end \d+ \w+ )(.)/$1 . ($2 eq '0' ? 1 : 0)/er);
    $other->('the outcome changed', qr/it was \w+, not gone/, $text =~ s/(end \d+) \w+/$1 gone/r);
    $other->('a check past the end', qr/another flight by frame 64000/, $text =~ s/(end)/check 64000 0123456789abcdef\n$1/r);
    $other->('longer than it was', qr/another flight by frame 19999/, $text =~ s/end \d+/end 19999/r);
    $other->('another engine', qr/flown by engine 7, and this is engine 1$/, $text =~ s/engine 1/engine 7/r);
    $other->('a start it may not have', qr/lean is not between/, $text =~ s/lean -2/lean -200/r);
    ok(!eval { $R->parse($text =~ s/engine 1/engine 7/r)->replay; 1 }, 'another engine\'s is not replayed');
};

subtest 'part of it' => sub {
    my $at = $record->replay(100);
    is($at->frame, 100, 'as far as a frame');
    is(scalar(() = $at->log), 0, 'and not what was put in at it');
    is(scalar(() = $record->replay(101)->log), 2, 'which is in by the next');
    $at->input(wind => -30);
    $at->fly;
    isnt($at->hash, $flight->hash, 'from there it can be flown on as another flight');
    is_deeply([ $at->record->verify ], [ 1, $at->outcome ], 'which is a record like any other');
    is($record->replay(1_000_000)->hash, $flight->hash, 'past the end is the end');

    my $left = Rocket::Touchdown::Flight->new(seed => 5);
    $left->frames(50);
    $left->input(kick => 10);
    my $open = $left->record;
    is($open->outcome, 'flying', 'one that was left in the air');
    is(scalar(() = $open->replay->log), 1, 'has even what was put in last');
    is_deeply([ $open->verify ], [ 1, 'flying' ], 'and verifies');
};

done_testing;
