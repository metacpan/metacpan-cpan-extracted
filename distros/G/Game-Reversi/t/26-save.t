#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use FindBin;
use File::Temp qw(tempdir);
use IPC::Open3 qw(open3);
use Symbol qw(gensym);

use Game::Reversi;
use Game::Reversi::Board;
use Game::Reversi::Terminal;
use Game::Terminal::Kit::Save;

# SAVED, CARRIED ON AND WATCHED AGAIN. The program is run as a person at a
# pipe would run it, and judged by the files it writes and what it prints.

my $script = "$FindBin::Bin/../bin/reversi";
my @libs = map { "-I$_" } grep { !ref } @INC;
my @FIXED = ('--variant', 'othello', '--level', '1', '--seed', 'save test');

sub run {
	my ($args, $typed) = @_;
	my ($in, $out);
	my $err = gensym;
	local $ENV{NO_COLOR} = 1;
	my $pid = open3($in, $out, $err, $^X, @libs, $script, @$args);
	binmode $_ for $in, $out, $err;
	print {$in} defined $typed ? $typed : "quit\n";
	close $in;
	my $said = do { local $/; <$out> };
	my $complained = do { local $/; <$err> };
	waitpid $pid, 0;
	utf8::decode($_) for grep { defined } $said, $complained;
	return ($said // '', $complained // '', $? >> 8);
}

my $dir = tempdir(CLEANUP => 1);

# two turns of dark: d3, and then the first square dark can play after the
# program's reply, found by asking the game rather than written in here
my $TWO = do {
	run([ @FIXED ], "d3\nsave $dir/first.save\nquit\n");
	my $game = Game::Reversi->from_text(Game::Terminal::Kit::Save->read_file("$dir/first.save")->current);
	my ($move) = @{ $game->legal('b') };
	"d3\n" . Game::Reversi::Board->name_of($move->square) . "\n";
};

subtest 'save, only when asked' => sub {
	my $file = "$dir/game.save";
	my (undef, undef, $status) = run([ @FIXED, '--save', $file ], "${TWO}quit\n");
	ok(!-e $file, 'a game played and left writes nothing');

	my ($said) = run([ @FIXED, '--save', $file ], "${TWO}save\nquit\n");
	like($said, qr/the game is saved to \Q$file\E\./, 'save says where');
	my $save = Game::Terminal::Kit::Save->read_file($file, game => 'reversi');
	is_deeply($save->settings, { level => 1, variant => 'othello', colour => 'b', seed => 'save test' }, 'with the settings');
	like($save->current, qr/^d3/m, 'and the game as it stood');
	cmp_ok(scalar @{ $save->past }, '>=', 1, 'and the turns before it');

	my $named = "$dir/Named Game.save";
	run([@FIXED], "d3\nsave $named\nquit\n");
	ok(-s $named, 'save FILE writes that file, its name as it was typed');
};

subtest '--resume' => sub {
	my $file = "$dir/resume.save";
	run([ @FIXED, '--save', $file ], "${TWO}save\nquit\n");
	my $saved = Game::Terminal::Kit::Save->read_file($file);

	my ($said, $complained, $status) = run([ '--resume', $file ], "save $dir/again.save\nquit\n");
	is($complained, '', 'carried on with nothing to complain of');
	like($said, qr/The Othello opening/, 'with the variant it was saved with, not given again');
	my $again = Game::Terminal::Kit::Save->read_file("$dir/again.save");
	is($again->current, $saved->current, 'at the turn it was saved at');
	is_deeply([ $again->past ], [ $saved->past ], 'with the same turns to take back');

	run([ '--resume', $file ], "undo\nsave $dir/undone.save\nquit\n");
	my $undone = Game::Terminal::Kit::Save->read_file("$dir/undone.save");
	is($undone->current, $saved->past->[-1], 'undo takes back a turn played before the save');

	run([ '--resume', $file, '--level', '4' ], "save $dir/level.save\nquit\n");
	is(Game::Terminal::Kit::Save->read_file("$dir/level.save")->settings->{level}, 4, 'the command line overrules a setting');

	my $elsewhere = "$dir/elsewhere.save";
	run([ '--resume', $file, '--save', $elsewhere ], "save\nquit\n");
	ok(-s $elsewhere, '--save with --resume: save writes there');
	my ($back) = run([ '--resume', $file ], "save\nquit\n");
	like($back, qr/the game is saved to \Q$file\E\./, 'and without it, back to the file it came from');
};

subtest '--replay' => sub {
	my $file = "$dir/replay.save";
	run([ @FIXED, '--save', $file ], "${TWO}undo\nsave\nquit\n");
	my ($said, $complained, $status) = run([ '--replay', $file ], '');
	is($status, 0, 'watched off a terminal, to the end');
	is($complained, '', 'with nothing on STDERR');
	like($said, qr/Reversi, a replay of \Q$file\E, saved /, 'saying what it is');
	my @steps = $said =~ /^(step \d+ of \d+.*)$/mg;
	cmp_ok(scalar @steps, '>=', 3, 'every step written out: ' . scalar @steps);
	like(join("\n", @steps), qr/where it was saved\n.*undone before it was saved\z/s, 'to the one saved at and past it');
	like($said, qr/discs: \S \d+   \S \d+/, 'each with its board');
};

subtest 'what is refused' => sub {
	my $file = "$dir/refuse.save";
	run([ @FIXED, '--save', $file ], "save\nquit\n");
	my $other = "$dir/other.save";
	Game::Terminal::Kit::Save->new(name => 'chess', current => 'x')->write_file($other);
	for my $case ([ [ '--resume', $file, '--replay', $file ], qr/give one of them/ ],
	              [ [ '--replay', $file, '--save', "$dir/x.save" ], qr/--replay writes nothing/ ],
	              [ [ '--resume', "$dir/none.save" ], qr/there is no file/ ],
	              [ [ '--replay', $other ], qr/is a saved game of chess, not of reversi/ ]) {
		my ($args, $like) = @$case;
		my ($said, $why, $code) = run($args);
		is($code, 2, "@$args: exit 2");
		like($why, qr/\Areversi: .+\.\n\z/, 'one sentence');
		like($why, $like, 'saying why');
	}
};

subtest 'S on the keys' => sub {
	my $file = "$dir/keys.save";
	my @keys = split //, "S\rq";
	my $output = '';
	open my $out, '>', \$output or die $!;
	my $t = Game::Reversi::Terminal->new(out => $out, level => 1, variant => 'othello', seed => 'keys',
		ascii => 1, keysource => sub { shift @keys }, picking => 1, save_file => $file);
	$t->start;
	ok(-s $file, 'S and enter save to the file given');
	like($output, qr/save to: \Q$file\E/, 'offered, already typed');
	like($output, qr/the game is saved to \Q$file\E\./, 'and said');
	like($output, qr/S save/, 'and S is among the keys under the board');
};

subtest 'replay_lines and read_save' => sub {
	my $t = Game::Reversi::Terminal->new(quiet => 1, ascii => 1);
	my $game = Game::Reversi->new(variant => 'othello', seed => 'r');
	my @lines = $t->replay_lines($game);
	like(join("\n", @lines), qr/discs: X 2   O 2/, 'the board and the discs');
	my ($save, $why) = Game::Reversi::Terminal->read_save("$dir/none.save");
	is($save, undef, 'read_save of nothing');
	like($why, qr/\Athere is no file/, 'says why, plainly');
};

done_testing;
