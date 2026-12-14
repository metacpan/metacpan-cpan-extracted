#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Cwd ();
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Frames qw(meta);
use Video::Kaleidoscope qw(kaleidoscope);

# The program's four options for what a video says of itself: --tag,
# --cover, --recipe and --chapters.

eval { alarm 600 };

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
my $program = File::Spec->catfile($here, File::Spec->updir, 'bin', 'kaleidoscope');
$program = File::Spec->catfile($here, File::Spec->updir, 'blib', 'script', 'kaleidoscope') unless -f $program;
plan skip_all => 'the program is not beside the tests' unless -f $program;

my $dir = File::Temp::tempdir(CLEANUP => 1);
my @inc = map { "-I$_" } grep { !ref } map { File::Spec->rel2abs($_) } @INC;
sub path { File::Spec->catfile($dir, @_) }
sub bytes_of { my ($file) = @_; open my $in, '<:raw', $file or die "cannot read $file: $!"; local $/; return scalar <$in> }

# The program run as a program, in the directory of the test's own, with
# its standard output and standard error each in a file: never a terminal.
# Each file is read back as text, so a line ends "\n" here on every system.
sub run {
    my (@arguments) = @_;
    my $pid = fork;
    die "cannot fork: $!" unless defined $pid;
    if (!$pid) {
        chdir $dir or die "cannot go to $dir: $!";
        open STDIN, '<', File::Spec->devnull or die $!;
        open STDOUT, '>', 'out.txt' or die $!;
        open STDERR, '>', 'err.txt' or die $!;
        exec { $^X } $^X, @inc, $program, @arguments or die "cannot run $^X: $!";
    }
    waitpid $pid, 0;
    my %ran = (exit => $? >> 8, signal => $? & 127);
    for my $name (qw(out err)) {
        open my $fh, '<', path("$name.txt") or die $!;
        local $/;
        $ran{$name} = <$fh>;
        close $fh;
    }
    return \%ran;
}
sub first_line { my ($text) = @_; return ($text =~ /\A([^\n]*)/)[0] }

my @colours = qw(ff0044 ffd400 0b3d91);
my @small = qw(--size 32 --seconds 1);
my $cover = "\x89PNG\r\n\x1A\n a cover that is no picture past its first bytes";
{
    open my $out, '>:raw', path('cover.png') or die $!;
    print {$out} $cover;
    close $out or die $!;
}

# Every option at once.
{
    my $ran = run('--seed', 'tulip', '--seed', 'amber', '--blend', '0', '--out', 'said.mp4', @small, '--tag', "title=Caf\xC3\xA9", '--tag=artist=LNATION', '--tag', 'track=3/12',
                  '--tag', 'season=3', '--tag', 'comment=a=b', '--cover', 'cover.png', '--recipe', '--chapters', @colours);
    is_deeply([ $ran->{exit}, $ran->{err} ], [ 0, '' ], 'the program writes a video with tags, a cover, its recipe and its chapters') or diag $ran->{err};
    like($ran->{out}, qr/^said\.mp4: 60 frames, \d+ bytes$/m, 'and says the file as it always does');
    my $read = meta(path('said.mp4'));
    is_deeply([ @$read{qw(title artist track season comment cover)} ], [ "Caf\x{E9}", 'LNATION', [ 3, 12 ], 3, 'a=b', $cover ],
              'text is read as the UTF-8 a terminal gives, a track is its two numbers, a number is a number, a value may hold an equals sign, and the cover is the file\'s bytes');
    is_deeply([ map { [ @$_{qw(frame title)} ] } @{ $read->{chapters} } ], [ [ 0, 'tulip' ], [ 30, 'amber' ] ], 'a chapter for each seed');
    is_deeply($read->{keys}, { 'kaleidoscope.version' => Video::Kaleidoscope->VERSION, 'kaleidoscope.colours' => 'ff0044 ffd400 0b3d91', 'kaleidoscope.size' => '32',
                               'kaleidoscope.seconds' => '1', 'kaleidoscope.blend' => '0', 'kaleidoscope.seeds' => '2', 'kaleidoscope.seed.1' => 'tulip', 'kaleidoscope.seed.2' => 'amber' },
              'and the recipe: each option that makes the kaleidoscope, and not one that says where it goes or what it says');

    # The same from the module.
    my $k = kaleidoscope(colours => [@colours], seeds => [ 'tulip', 'amber' ], blend => 0, size => 32, seconds => 1);
    $k->write(path('module.mp4'), meta => { title => "Caf\x{E9}", artist => 'LNATION', track => [ 3, 12 ], season => 3, comment => 'a=b', cover => $cover }, recipe => 1, chapters => 1);
    ok(bytes_of(path('module.mp4')) eq bytes_of(path('said.mp4')), 'the file is, byte for byte, the one the module writes when it is asked for the same');

    # The recipe of the program's file makes its frames.
    my $keys = $read->{keys};
    my $again = kaleidoscope(colours => [ split ' ', $keys->{'kaleidoscope.colours'} ], seeds => [ map { $keys->{"kaleidoscope.seed.$_"} } 1 .. $keys->{'kaleidoscope.seeds'} ],
                             map { $_ => $keys->{"kaleidoscope.$_"} } qw(size seconds blend));
    is(scalar(grep { $again->frame($_) ne $k->frame($_) } 0, 29, 59), 0, 'and a kaleidoscope made from its recipe has its frames');
}

# One at a time, and none.
{
    my $plain = run('--seed', 'tulip', '--out', 'plain.mp4', @small, @colours);
    is($plain->{exit}, 0, 'with none of the four a video is written') or diag $plain->{err};
    is_deeply(meta(path('plain.mp4')), {}, 'which says nothing of itself');
    my $k = kaleidoscope(colours => [@colours], seed => 'tulip', size => 32, seconds => 1);
    $k->write(path('module.mp4'));
    ok(bytes_of(path('plain.mp4')) eq bytes_of(path('module.mp4')), 'and is the bytes the module writes with nothing asked');
    for my $case ([ 'a tag', [ '--tag', 'title=Tulip' ], { title => 'Tulip' } ], [ 'a cover', [ '--cover', 'cover.png' ], { cover => $cover } ],
                  [ 'chapters', ['--chapters'], { chapters => [ { frame => 0, title => 'tulip', at => [ 0, 30 ] } ] } ],
                  [ 'a tag that is no UTF-8', [ '--tag', "title=caf\xE9" ], { title => "caf\x{E9}" } ]) {
        my ($what, $options, $want) = @$case;
        my $ran = run('--seed', 'tulip', '--out', 'one.mp4', @small, @$options, @colours);
        is_deeply([ $ran->{exit}, meta(path('one.mp4')) ], [ 0, $want ], "$what alone is what the file says") or diag $ran->{err};
    }
    my $ran = run('--seed', 'tulip', '--out', 'recipe.mp4', @small, '--recipe', @colours);
    is_deeply([ sort keys %{ meta(path('recipe.mp4'))->{keys} } ], [ map { "kaleidoscope.$_" } qw(colours seconds seed size version) ], 'the recipe alone is five keys for these options');
    $ran = run('--seed', 'tulip', '--out', 'both.mp4', '--still', 'still.png', @small, '--tag', 'title=Tulip', @colours);
    is_deeply([ $ran->{exit}, meta(path('both.mp4')), -s path('still.png') ? 1 : 0 ], [ 0, { title => 'Tulip' }, 1 ], 'with a still and a video both written, the video says what was asked') or diag $ran->{err};
}

# Mistakes.
{
    unlink path('x.mp4');
    my @mistakes = (
        [ 'a tag with no equals sign', [ '--tag', 'title' ], 2, qr/\Akaleidoscope: --tag takes NAME=VALUE\z/ ],
        [ 'a tag with no name', [ '--tag', '=Tulip' ], 2, qr/\Akaleidoscope: --tag takes NAME=VALUE\z/ ],
        [ 'a tag given twice', [ '--tag', 'title=a', '--tag', 'title=b' ], 2, qr/\Akaleidoscope: --tag title was given twice\z/ ],
        [ 'a tag whose value is the colour after it', ['--tag'], 2, qr/\Akaleidoscope: --tag takes NAME=VALUE\z/ ],
        [ 'a recipe with a value', ['--recipe=yes'], 2, qr/\Akaleidoscope: --recipe takes no value\z/ ],
        [ 'chapters with a value', ['--chapters=1'], 2, qr/\Akaleidoscope: --chapters takes no value\z/ ],
        [ 'a tag that is no metadata', [ '--tag', 'tittle=Tulip' ], 1, qr/\Akaleidoscope: no metadata is called tittle\z/ ],
        [ 'a season that is a word', [ '--tag', 'season=many' ], 1, qr/\Akaleidoscope: season is a whole number from 0 to \d+\z/ ],
        [ 'a track of one number', [ '--tag', 'track=3' ], 1, qr/\Akaleidoscope: track is a list of two whole numbers from 0 to 65535\z/ ],
        [ 'a cover that is not there', [ '--cover', 'nowhere.png' ], 1, qr/\Akaleidoscope: nowhere\.png could not be read: \S/ ],
        [ 'a cover that is a directory', [ '--cover', $dir ], 1, qr/\Akaleidoscope: .* could not be read: \S|\Akaleidoscope: cover is a JPEG or a PNG picture/ ],
        [ 'a cover that is no picture', [ '--cover', 'out.txt' ], 1, qr/\Akaleidoscope: cover is a JPEG or a PNG picture, or a list of up to 16\z/ ],
    );
    for my $mistake (@mistakes) {
        my ($what, $options, $exit, $want) = @$mistake;
        my $ran = run('--seed', 'tulip', '--out', 'x.mp4', @small, @$options, @colours);
        is($ran->{exit}, $exit, "$what: the program exits $exit");
        like(first_line($ran->{err}), $want, 'and says why in its first line');
    }
    my $last = run('--seed', 'tulip', '--out', 'x.mp4', @small, @colours, '--tag');
    is_deeply([ $last->{exit}, first_line($last->{err}) ], [ 2, 'kaleidoscope: --tag needs a value' ], 'a tag with nothing after it needs a value');
    $last = run('--seed', 'tulip', '--out', 'x.mp4', @small, @colours, '--cover');
    is_deeply([ $last->{exit}, first_line($last->{err}) ], [ 2, 'kaleidoscope: --cover needs a value' ], 'and so does a cover');
    ok(!-e path('x.mp4'), 'after each of them no video is written');
    for my $option ([ '--tag', 'title=Tulip' ], [ '--cover', 'cover.png' ], ['--recipe'], ['--chapters']) {
        my $ran = run('--seed', 'tulip', '--still', 'only.png', @small, @$option, @colours);
        is_deeply([ $ran->{exit}, first_line($ran->{err}) ], [ 2, "kaleidoscope: $option->[0] is of the video, and --still or --tile with no --out writes none" ],
                  "$option->[0] with a still and no video is a mistake");
    }
    ok(!-e path('only.png'), 'and no picture is written either');
    my $help = run('--help');
    like($help->{out}, qr/\[--tag NAME=VALUE\] \[--cover FILE\] \[--recipe\] \[--chapters\]/, 'the usage names the four');
}

done_testing;
