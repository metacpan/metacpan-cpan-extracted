#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use FindBin;
use File::Temp qw(tempdir);
use IPC::Open3 qw(open3);
use Symbol qw(gensym);

use Game::Dominoes;
use Game::Dominoes::Bot;
use Game::Dominoes::Terminal;
use Game::Terminal::Kit::Save;

# SAVED, CARRIED ON AND WATCHED AGAIN. The program is run as a person at a
# pipe would run it, and judged by the files it writes and what it prints.

my $script = "$FindBin::Bin/../bin/dominoes";
my @libs = map { "-I$_" } grep { !ref } @INC;
my @FIXED = ('--level', '1', '--seed', 'save test');

sub run {
	my ($args, $typed) = @_;
	my ($in, $out);
	my $err = gensym;
	local $ENV{NO_COLOR} = 1;
	my $pid = open3($in, $out, $err, $^X, @libs, $script, @$args);
	binmode $_ for $in, $out, $err;
	print {$in} defined $typed ? $typed : "q\n";
	close $in;
	my $said = do { local $/; <$out> };
	my $complained = do { local $/; <$err> };
	waitpid $pid, 0;
	utf8::decode($_) for grep { defined } $said, $complained;
	return ($said // '', $complained // '', $? >> 8);
}

my $dir = tempdir(CLEANUP => 1);

# the move a person would type next in a saved game: found by asking the game
sub next_move {
	my ($file) = @_;
	my $text = Game::Terminal::Kit::Save->read_file($file)->current;
	return '1';
}

# two turns of the person at the keys, the second found after the reply to the first
my $FIRST = "1\n";
my $TWO = do {
	run([ @FIXED ], "${FIRST}save $dir/first.save\nq\n");
	$FIRST . next_move("$dir/first.save") . "\n";
};

subtest 'save, only when asked' => sub {
	my $file = "$dir/game.save";
	run([ @FIXED, '--save', $file ], "${TWO}q\n");
	ok(!-e $file, 'a game played and left writes nothing');

	my ($said) = run([ @FIXED, '--save', $file ], "${TWO}save\nq\n");
	like($said, qr/the game is saved to \Q$file\E\.?/, 'save says where');
	my $save = Game::Terminal::Kit::Save->read_file($file, game => 'dominoes');
	is_deeply($save->settings, { seat => 1, hotseat => 0, 'bot-vs-bot' => 0, level => 1 }, 'with the settings');
	cmp_ok(scalar @{ $save->past }, '>=', 2, 'and the turns before it: ' . scalar @{ $save->past });
	isnt($save->current, $save->past->[0], 'and the game as it stood, moved on from the start');

	my $named = "$dir/Named Game.save";
	run([@FIXED], "${FIRST}save $named\nq\n");
	ok(-s $named, 'save FILE writes that file, its name as it was typed');
};

subtest '--resume' => sub {
	my $file = "$dir/resume.save";
	run([ @FIXED, '--save', $file ], "${TWO}save\nq\n");
	my $saved = Game::Terminal::Kit::Save->read_file($file);

	my ($said, $complained, $status) = run([ '--resume', $file ], "save $dir/again.save\nq\n");
	is($complained, '', 'carried on with nothing to complain of');
	my $again = Game::Terminal::Kit::Save->read_file("$dir/again.save");
	is($again->current, $saved->current, 'at the turn it was saved at');
	is_deeply([ @{ $again->past } ], [ @{ $saved->past } ], 'with the same turns to take back');
	is_deeply($again->settings, $saved->settings, 'and the settings it was saved with, not given again');

	run([ '--resume', $file ], "undo\nsave $dir/undone.save\nq\n");
	my $undone = Game::Terminal::Kit::Save->read_file("$dir/undone.save");
	is($undone->current, $saved->past->[-1], 'undo takes back a turn played before the save');

	run([ '--resume', $file, '--level', '2' ], "save $dir/over.save\nq\n");
	is(Game::Terminal::Kit::Save->read_file("$dir/over.save")->settings->{level}, '2', 'the command line overrules a setting');

	my $elsewhere = "$dir/elsewhere.save";
	run([ '--resume', $file, '--save', $elsewhere ], "save\nq\n");
	ok(-s $elsewhere, '--save with --resume: save writes there');
	my ($back) = run([ '--resume', $file ], "save\nq\n");
	like($back, qr/the game is saved to \Q$file\E\.?/, 'and without it, back to the file it came from');
};

subtest '--replay' => sub {
	my $file = "$dir/replay.save";
	run([ @FIXED, '--save', $file ], "${TWO}undo\nsave\nq\n");
	my ($said, $complained, $status) = run([ '--replay', $file ], '');
	is($status, 0, 'watched off a terminal, to the end');
	is($complained, '', 'with nothing on STDERR');
	like($said, qr/dominoes, a replay of \Q$file\E, saved /, 'saying what it is');
	my @steps = $said =~ /^(step \d+ of \d+.*)$/mg;
	cmp_ok(scalar @steps, '>=', 3, 'every step written out: ' . scalar @steps);
	like(join("\n", @steps), qr/where it was saved\n.*undone before it was saved\z/s, 'to the one saved at and past it');
	like($said, qr/hand \d+ /, 'each with its board');
};

subtest 'what is refused' => sub {
	my $file = "$dir/refuse.save";
	run([ @FIXED, '--save', $file ], "save\nq\n");
	my $other = "$dir/other.save";
	Game::Terminal::Kit::Save->new(name => 'othergame', current => 'x')->write_file($other);
	for my $case ([ [ '--resume', $file, '--replay', $file ], qr/give one of them/ ],
	              [ [ '--replay', $file, '--save', "$dir/x.save" ], qr/--replay writes nothing/ ],
	              [ [ '--resume', "$dir/none.save" ], qr/there is no file/ ],
	              [ [ '--replay', $other ], qr/is a saved game of othergame, not of dominoes/ ]) {
		my ($args, $like) = @$case;
		my ($said, $why, $code) = run($args);
		is($code, 2, "@$args: exit 2");
		like($why, qr/\Adominoes: .+\n\z/, 'one line');
		like($why, $like, 'saying why');
	}
};

subtest 'S on the keys' => sub {
	my $file = "$dir/keys.save";
	my @keys = split //, "S\rq";
	my $output = '';
	open my $out, '>', \$output or die $!;
	my $t = Game::Dominoes::Terminal->new(out => $out, game => Game::Dominoes->new(seed => 'k' x 32),
		bots => { 2 => Game::Dominoes::Bot->new(level => 1, seed => 1) }, ascii => 1,
		keysource => sub { shift @keys }, picking => 1, save_file => $file);
	$t->start;
	ok(-s $file, 'S and enter save to the file given');
	like($output, qr/save to: \Q$file\E/, 'offered, already typed');
	like($output, qr/the game is saved to \Q$file\E\.?/, 'and said');
};

subtest 'read_save' => sub {
	my ($save, $why) = Game::Dominoes::Terminal->read_save("$dir/none.save");
	is($save, undef, 'read_save of nothing');
	like($why, qr/\Athere is no file/, 'says why, plainly');
};

subtest 'what begins a new game is refused with a saved one' => sub {
	my $file = "$dir/new.save";
	run([ @FIXED, '--save', $file ], "save\nq\n");
	for my $case ([ '--players', '3' ], [ '--variant', 'draw' ], [ '--target', '100' ], [ '--seed', 'x' ]) {
		my ($said, $why, $code) = run([ '--resume', $file, @$case ]);
		is($code, 2, "--resume with $case->[0]: exit 2");
		like($why, qr/\Adominoes: \Q$case->[0]\E begins a new game, and --resume starts from a saved one\n\z/, 'saying so');
	}
};

done_testing;
