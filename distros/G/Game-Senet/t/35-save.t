use strict;
use warnings;
use Test::More;
use Symbol qw(gensym);
use File::Temp qw(tempdir);

use Game::Senet;
use Game::Senet::Terminal;
use Game::Terminal::Kit::History;
use Game::Terminal::Kit::Save;
my $T = 'Game::Senet::Terminal';

# SAVED, CARRIED ON AND WATCHED AGAIN, from inside the terminal: what a save
# holds, where it goes, the S key, and the files it reads. The command line
# that starts all of this is t/26's.

{
    package Local::Out;
    sub TIEHANDLE { my $text = ''; return bless \$text, shift }
    sub PRINT     { my $self = shift; $$self .= join '', @_; return 1 }
    sub PRINTF    { my $self = shift; $$self .= sprintf shift, @_; return 1 }
    sub BINMODE   { 1 }
    sub FILENO    { -1 }
    sub CLOSE     { 1 }

    package Local::In;
    sub TIEHANDLE { my ($class, @lines) = @_; return bless [@lines], $class }
    sub READLINE  { my $self = shift; return @$self ? shift(@$self) . "\n" : undef }
    sub EOF       { !@{ $_[0] } }
    sub BINMODE   { 1 }
    sub FILENO    { -1 }
    sub CLOSE     { 1 }
}

my $dir = tempdir(CLEANUP => 1);

# a terminal that reads typed lines, or keys when keys are given
sub terminal {
    my (%with) = @_;
    my $keys = delete $with{keys};
    my $lines = delete $with{lines} || [];
    my ($in, $out) = (gensym, gensym);
    tie *$in, 'Local::In', @$lines;
    my $written = tie *$out, 'Local::Out';
    my @chars = map { split // } @{ $keys || [] };
    my $t = $T->new(in => $in, out => $out, interactive => $keys ? 1 : 0, colour => 0, unicode => 0,
        picking => $keys ? 1 : 0, pace => 0, seed => 'facade 46', first => 'light', mode => 'hotseat',
        ($keys ? (keysource => sub { shift @chars }) : ()), %with);
    return ($t, $written);
}

# four plies, each the first move on the list
sub four_turns {
    my ($t) = @_;
    $t->person_turn;
    $t->command('1'), $t->_tell(0), $t->person_turn for 1 .. 4;
    return $t;
}

subtest 'what a save holds' => sub {
    my ($t) = terminal(level => 2);
    four_turns($t);
    my $file = "$dir/holds.save";
    ok($t->save($file), 'save gives back true');
    like($t->events->[-1], qr/\AThe game is saved to \Q$file\E\.\z/, 'and says where');
    my $save = Game::Terminal::Kit::Save->read_file($file, game => 'senet');
    is_deeply($save->settings, { mode => 'hotseat', side => 'light', level => 2, first => 'light', pieces => 5, rules => 'kendall' },
        'the settings it was played with');
    is($save->version, $Game::Senet::Terminal::VERSION, 'the version that saved it');
    is($save->current, $t->game->to_text, 'the game as it is');
    is(scalar @{ $save->past }, $t->history->undo_count, 'and every turn to take back');
    is($t->history->file, $file, 'which the history now knows');
};

subtest 'where a save goes' => sub {
    my ($t) = terminal();
    is($t->save_default, 'senet.save', 'when nobody has said: senet.save');
    ($t) = terminal(save_file => "$dir/given.save");
    is($t->save_default, "$dir/given.save", 'the file the terminal was given');
    ($t) = terminal(record => "$dir/recorded.save");
    is($t->save_default, "$dir/recorded.save", 'record is the old name for it');
    $t->save("$dir/elsewhere.save");
    is($t->save_default, "$dir/elsewhere.save", 'and once it has saved, the file it saved to');
};

subtest 'a save that fails' => sub {
    my ($t) = terminal();
    my $file = "$dir/no/such/dir/x.save";
    ok(!$t->save($file), 'save gives back false');
    like(join("\n", @{ $t->screen('plain') }), qr/The game was not saved: cannot write \Q$file\E/, 'and says why');
    ok(!-e $file, 'and there is no file');
    is($t->history->file, undef, 'and the history still knows no file');
};

subtest 'S, on the keys' => sub {
    my $file = "$dir/keys.save";
    my ($t, $written) = terminal(keys => [ 'S', "\n", 'q', 'q' ], save_file => $file);
    is($t->start, 0, 'S, enter, and leave');
    ok(-s $file, 'the file given was written');
    like($$written, qr/save to: \Q$file\E/, 'having been offered, already typed');

    my $other = "$dir/typed.save";
    ($t) = terminal(keys => [ 'S', "\x7f" x length($file), $other, "\n", 'q', 'q' ], save_file => $file);
    $t->start;
    ok(-s $other, 'rubbed out and another typed, that one is written');

    my $none = "$dir/escaped.save";
    ($t, $written) = terminal(keys => [ 'S', "\e", 'q', 'q' ], save_file => $none);
    $t->start;
    ok(!-e $none, 'escape saves nothing');
    unlike($$written, qr/was not saved/, 'and is no failure');
};

subtest 'a history put back' => sub {
    my ($before) = terminal();
    four_turns($before);
    my $save = $before->history->saved($before->game);
    my $history = Game::Terminal::Kit::History->new(save => sub { $_[0]->to_text },
        load => sub { Game::Senet->from_text($_[0]) });
    my $game = $history->resume($save);
    my ($t) = terminal(game => $game, history => $history);
    is($t->history->undo_count, $before->history->undo_count, 'a terminal given a resumed history keeps it');
    is($t->history->name, 'senet', 'and names it');
    $t->person_turn;
    is($t->history->undo_count, $before->history->undo_count, 'the turn it carries on at is no new step');
    ok($t->take_back, 'and a turn from before can be taken back');
};

subtest 'read_save' => sub {
    my ($t) = terminal();
    four_turns($t);
    my $file = "$dir/read.save";
    $t->save($file);
    my $save = $T->read_save($file);
    isa_ok($save, 'Game::Terminal::Kit::Save', 'a save');
    is($save->file, $file, 'that knows its file');

    my $record = "$dir/old.txt";
    open my $fh, '>', $record or die;
    print {$fh} $t->game->to_record;
    close $fh;
    my $one = $T->read_save($record);
    is($one->count, 1, 'a record from before saves, to carry on: one step');
    is($one->current, $t->game->to_text, 'the game it records');
    is($one->file, $record, 'which knows its file');
    my $plies = $T->read_save($record, steps => 'ply');
    cmp_ok($plies->count, '>', 1, 'to watch: a step for each turn it can stop at (' . $plies->count . ')');
    is($plies->current, $t->game->to_text, 'up to the game it records');
    is(Game::Senet->from_text(($plies->steps)[0])->ply, 0, 'from the start');

    my ($none, $why) = $T->read_save("$dir/none.save");
    is($none, undef, 'no file: no save');
    like($why, qr/\Athere is no file /, 'and why, with no module name in it');
    open $fh, '>', "$dir/junk.txt" or die;
    print {$fh} "nothing like a game\n";
    close $fh;
    (undef, $why) = $T->read_save("$dir/junk.txt");
    like($why, qr/is not a game I can replay/, 'neither a save nor a record');
};

subtest 'replay_lines' => sub {
    my ($t) = terminal();
    my $start = $t->game;
    four_turns($t);
    my $later = $t->game;
    $t->game($start);
    my @lines = $t->replay_lines($later);
    is_deeply([ @lines[0 .. scalar(@{ $t->board_lines }) - 1] ], do { $t->game($later); my $b = $t->board_lines; $t->game($start); $b },
        'the board of the game given');
    my $last = $later->log->[-1];
    like(join("\n", @lines), qr/\Q@{[ $t->_describe($last) ]}\E/, 'and its last turns');
    is($t->game, $start, 'and the terminal still has its own game');
};

done_testing();
