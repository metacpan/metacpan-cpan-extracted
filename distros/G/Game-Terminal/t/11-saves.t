#!perl
use 5.014;
use strict;
use warnings;
use Test::More;
use File::Temp qw/tempdir/;
use File::Spec;
use lib 't/lib';

use Game::Terminal;
use Game::Terminal::Menu;
use Game::Terminal::Kit::Save;

# A SAVED GAME, CARRIED ON OR WATCHED FROM THE MENU. The options screen of a
# game that keeps saves has two rows under Play; each lists the saves of that
# game it finds and starts the game with --resume or --replay and the one
# chosen.

my $dir = tempdir(CLEANUP => 1);
sub path { return File::Spec->catfile($dir, @_) }

sub saved {
	my ($name, $file, $when, $turns) = @_;
	my $save = Game::Terminal::Kit::Save->new(name => $name, current => 'now', past => [ ('x') x ($turns - 1) ]);
	$save->write_file(path($file));
	$save->saved_at($when);
	open my $fh, '>', path($file) or die $!;
	print {$fh} $save->as_text;
	close $fh;
	return path($file);
}

my $older = saved('saver', 'older.save', '2026-11-01T10:00:00Z', 3);
my $newer = saved('saver', 'newer.save', '2026-11-13T09:30:00Z', 1);
saved('chess', 'chess.save', '2026-11-12T00:00:00Z', 2);

my %ROW = (key => 'saver', module => 'Game::Saver', class => 'Game::Saver::Terminal', blurb => 'a game that saves',
	family => 'board', players => '2', args => [], aliases => [], flags => {}, installed => 1);
my %PLAIN = (%ROW, key => 'plain', class => 'Game::Fake::Terminal', blurb => 'a game that does not');

sub menu {
	my ($keys, %option) = @_;
	my @chars = split //, defined $keys ? $keys : '';
	my $lines = delete $option{lines};
	my $typed = join '', map { "$_\n" } @{ $lines || [] };
	open my $in, '<', \$typed or die $!;
	my $output = '';
	open my $out, '>', \$output or die $!;
	my @ran;
	my $menu = Game::Terminal::Menu->new(
		in => $in, out => $out, interactive => 0, colour => 0, picking => 1,
		keysource => sub { shift @chars },
		games => [ { %ROW }, { %PLAIN } ],
		save_dir => $dir,
		runner => sub { my ($row, $argv) = @_; push @ran, [ $row->{key}, @{$argv} ]; return (0, undef) },
		%option,
	);
	return ($menu, \$output, \@ran);
}

my $DOWN = "\e[B";
my $UP = "\e[A";
my $ENTER = "\r";
my $ESCAPE = "\e";

subtest 'which games keep saves' => sub {
	plan tests => 5;
	ok Game::Terminal::saves({ %ROW }), 'a game whose class can read_save';
	ok !Game::Terminal::saves({ %PLAIN }), 'not one whose class cannot';
	ok !Game::Terminal::saves({ %ROW, installed => 0, class => 'Game::Not::There' }), 'nor one that is not there';
	ok Game::Terminal::saves({ %PLAIN, saves => 1 }), 'a row may say so itself';
	is_deeply [ map { $_->file } Game::Terminal::saved_games({ %ROW }, $dir) ], [ $newer, $older ],
		'saved_games: the saves of that game alone, the last saved first';
};

subtest 'resume, on the keys' => sub {
	plan tests => 6;
	my ($menu, $output, $ran) = menu("$ENTER$DOWN$ENTER$ENTER" . 'q');
	$menu->start;
	is_deeply $ran, [[ 'saver', '--resume', $newer ]], 'enter, down to Resume, enter, enter: the last save is carried on';
	like ${$output}, qr/^   Resume a saved game$/m, 'Resume is a row under Play';
	like ${$output}, qr/^   Replay a saved game$/m, 'and so is Replay';
	like ${$output}, qr/saver: carry on a saved game/, 'the list says what it is for';
	like ${$output}, qr/2 saved games of saver in \Q$dir\E, the last saved first:/, 'and how many there are';
	like ${$output}, qr/newer\.save\s+saved 2026-11-13 09:30 UTC, 1 turn$/m, 'each with when and how long';
};

subtest 'replay, and the older one' => sub {
	plan tests => 2;
	my ($menu, $output, $ran) = menu("$ENTER$DOWN$DOWN$ENTER$DOWN$ENTER" . 'q');
	$menu->start;
	is_deeply $ran, [[ 'saver', '--replay', $older ]], 'down twice to Replay, down to the older save: watched';
	like ${$output}, qr/saver: watch a saved game/, 'the list says so';
};

subtest 'backing out' => sub {
	plan tests => 2;
	my ($menu, $output, $ran) = menu("$ENTER$DOWN$ENTER$ESCAPE$ESCAPE" . 'q');
	$menu->start;
	is_deeply $ran, [], 'escape from the list, then from the form: nothing is started';
	($menu, $output, $ran) = menu("$ENTER$DOWN$ENTER$ESCAPE$UP$ENTER" . 'q');
	$menu->start;
	is_deeply $ran, [[ 'saver' ]], 'and back on the form, Play still plays';
};

subtest 'another file, typed' => sub {
	plan tests => 4;
	my $elsewhere = saved('saver', 'elsewhere.txt', '2026-11-13T00:00:00Z', 2);
	my ($menu, $output, $ran) = menu("$ENTER$DOWN$ENTER$UP$ENTER" . 'q', lines => [ $elsewhere ]);
	$menu->start;
	is_deeply $ran, [[ 'saver', '--resume', $elsewhere ]], 'the last row asks for a file, and the file typed is carried on';

	my $chess = path('chess.save');
	($menu, $output, $ran) = menu("$ENTER$DOWN$ENTER$UP$ENTER$ESCAPE$ESCAPE" . 'q', lines => [ $chess ]);
	$menu->start;
	is_deeply $ran, [], 'a save of another game is not started';
	like ${$output}, qr/\Q$chess\E is a saved game of chess, not of saver\./, 'and the list says why';

	($menu, $output, $ran) = menu("$ENTER$DOWN$ENTER$UP$ENTER$ESCAPE$ESCAPE" . 'q', lines => [ path('none.save') ]);
	$menu->start;
	like ${$output}, qr/There is no file \Q${\ path('none.save')}\E\./, 'nor a file that is not there';
};

subtest 'none found' => sub {
	plan tests => 2;
	my $empty = tempdir(CLEANUP => 1);
	my ($menu, $output, $ran) = menu("$ENTER$DOWN$ENTER$ESCAPE$ESCAPE" . 'q', save_dir => $empty);
	$menu->start;
	like ${$output}, qr/no saved games of saver in \Q$empty\E:/, 'says there are none';
	like ${$output}, qr/another file\s+type where it is/, 'and offers to type one';
};

subtest 'a game that keeps no saves' => sub {
	plan tests => 2;
	my ($menu, $output, $ran) = menu("$DOWN$ENTER$ENTER" . 'q');
	$menu->start;
	is_deeply $ran, [[ 'plain' ]], 'its form plays as it always has';
	unlike ${$output}, qr/Resume a saved game/, 'with no rows for saves';
};

subtest 'typed, without the keys' => sub {
	plan tests => 2;
	my ($menu, $output, $ran) = menu('', picking => 0, lines => [ '1', "--resume $newer", 'q' ]);
	$menu->start;
	is_deeply $ran, [[ 'saver', '--resume', $newer ]], 'the options line takes --resume';
	like ${$output}, qr/--resume FILE or --replay FILE for a saved game/, 'and says so for a game that keeps saves';
};

done_testing;
