use 5.016;
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Cwd qw(getcwd);
use App::AnteREPL;

{
    package GameScreen;
    sub dimensions {
        my ($self) = @_;
        my $size = shift @{ $self->{sizes} } or return;
        @{$self}{qw(width height)} = @$size;
    }
    sub render {
        my ($self, $rows, $legend) = @_;
        push @{ $self->{frames} }, $rows;
        die "Frame overflow\n" if @$rows > $self->{height};
        die "Legend missing RUN/STOP\n" unless $legend =~ /RUN\/STOP/;
    }
    sub key { shift @{ $_[0]{keys} } // 'ESC' }
}

my $cwd = getcwd();
chdir tempdir(CLEANUP => 1) or die $!;
for my $name ('breakout', 'rail-gunner') {
    my $repl = App::AnteREPL->new;
    $repl->load("$name.bperl");
    is $repl->{filename}, undef, "$name loads as a template";
    like $repl->source, qr/App::AnteREPL::Game->start/, "$name listing is editable";
    $repl->{screen} = bless {
        entered => 1, sizes => [[78, 21]], keys => ['CANCEL']
    }, 'GameScreen';
    $repl->run;
    ok $repl->{stopped_game}, "$name stops at a frame boundary";
    ok @{ $repl->{screen}{frames} }, "$name drew its first frame";
    $repl->{screen}{keys} = ['ESC'];
    $repl->dispatch('RRRRR');
    ok !$repl->{stopped_game}, 'Esc leaves the running game';
    $repl->{screen}{keys} = ['CANCEL'];
    {
        local $SIG{__WARN__} = sub { die @_ };
        $repl->run;
    }
    $repl->set_line(100_000, '# edit');
    ok !$repl->{stopped_game}, 'changing the listing clears CONT';
}
my $repl = App::AnteREPL->new;
$repl->load('rail-gunner.bperl');
$repl->{screen} = bless {
    entered => 1, sizes => [[20, 10], [78, 21], [78, 21]],
    keys => ['NONE', 'ENTER', 'CANCEL']
}, 'GameScreen';
$repl->run;
like $repl->{screen}{frames}[0][0], qr/Resize to 42x19/, 'resize reports the required geometry';
is $repl->{screen}{frames}[1][0], 'Enter to resume', 'growing waits for the player';
ok $repl->{stopped_game}, 'RUN/STOP works after resize';
my $frame = App::AnteREPL::Game::Frame->new(2, 4, 1);
$frame->tile(0, 0, 1);
$frame->tile(1, 0, 2);
$frame->tile(0, 3, 4);
$frame->tile(1, 3, 8);
is_deeply $frame->rows(2, 3), ['', "\x{2801}\x{2808}", "\x{2840}\x{2880}"],
    'all four corners render in their expected cells';
chdir $cwd or die $!;
my $screen = App::AnteREPL::Screen->new;
my $output = '';
open my $terminal, '>:encoding(UTF-8)', \$output or die $!;
$terminal->autoflush(1);
$screen->{out} = $terminal;
$screen->{entered} = 1;
$screen->terminal_size(12, 8);
$screen->render([" \x{2801}"], 'Keys');
like $output, qr/VRAM/, 'first game frame draws the border';
$output = '';
seek $terminal, 0, 0 or die $!;
$screen->render(["  \x{2801}"], 'Keys');
is $output, "\e[2;3H \xe2\xa0\x81", 'moving a Braille cell erases its previous position';
$output = '';
seek $terminal, 0, 0 or die $!;
$screen->render(["  \x{2801}"], 'Keys');
is $output, '', 'identical game frames write nothing';
$screen->terminal_size(14, 8);
$output = '';
seek $terminal, 0, 0 or die $!;
$screen->render(["  \x{2801}"], 'Keys');
like $output, qr/VRAM/, 'resizing redraws the border';

{
    package TimedGameScreen;
    our @ISA = ('GameScreen');
    sub key {
        my ($self, $wait) = @_;
        push @{ $self->{waits} }, $wait;
        my $clock = $self->{clock};
        $$clock += $wait if $wait > 0;
        return @{ $self->{waits} } < 10 ? 'NONE' : 'CANCEL';
    }
}
for my $draw_cost (0.04, 0.08) {
    my $clock = 0;
    my (@ticks, @draws);
    my $timed = bless { sizes => [[78, 21]], clock => \$clock }, 'TimedGameScreen';
    local $App::AnteREPL::Game::registration = [];
    App::AnteREPL::Game->start(
        width => 1, height => 1,
        tick => sub { push @ticks, $clock; return 1 },
        draw => sub { push @draws, $clock; $clock += $draw_cost },
    );
    no warnings 'redefine';
    local *App::AnteREPL::Game::_now = sub { $clock };
    my ($game) = @{ $App::AnteREPL::Game::registration };
    ok $game->play($timed), 'slow frames still respond to Ctrl-C';
    if ($draw_cost < 0.05) {
        is int(1000 * $ticks[5] + 0.5), 250, '40 ms draws sustain the 50 ms tick cadence';
    }
    else {
        ok @ticks > @draws && @ticks <= 2 * @draws, 'overload skips paints and bounds catch-up';
        ok scalar(grep { $_ == -1 } @{ $timed->{waits} }), 'overdue ticks poll for input without waiting';
    }
}
done_testing;
