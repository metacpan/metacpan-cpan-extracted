package Game::Saver::Terminal;

use strict;
use warnings;

use Game::Terminal::Kit::Save;

our $VERSION = '0.01';

# A game that keeps saves, as the games built on Game::Terminal::Kit 0.06
# do: read_save is what the launcher looks for.

our @CALLS;

sub options { return [] }

sub run {
	my ($class, @argv) = @_;
	push @CALLS, [@argv];
	return 0;
}

sub read_save {
	my ($class, $file) = @_;
	return Game::Terminal::Kit::Save->read_game($file, 'saver');
}

1;
