use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw(tempdir);
use FindBin;

require "$FindBin::Bin/../pvim";
my $dir = tempdir(CLEANUP => 1);
my $first = File::Spec->catfile($dir, 'first file.txt');
my $second = File::Spec->catfile($dir, 'second.txt');
for my $path ($first, $second) {
    open my $fh, '>:raw', $path or die $!;
    print {$fh} "first\r\nsecond\r\n";
    close $fh or die $!;
}

my $editor = PVim::Editor->new(PVim::Store->load($first));
$editor->key($_) for ("j", "l", "i", "X", "\e");
$editor->{view} = { top => 1, left => 1 };
$editor->ex("tabedit $second");
is($editor->{b}{path}, $second, 'open second document');
$editor->key($_) for ("i", "Y", "\e", "g", "T");
is_deeply([@{$editor}{qw(row col)}], [1,1], 'restore first tab cursor');
is_deeply($editor->{view}, {top => 1, left => 1}, 'restore both scroll offsets');
is($editor->{b}->line(1), 'sXecond', 'first tab retains unsaved edit');
eval { $editor->ex('qa') };
like($@, qr/Unsaved changes/, 'quit all rejects unsaved edits');
$editor->ex('wq');
is($editor->{b}->line(0), 'Yfirst', 'save and close leaves second tab edited');
eval { $editor->ex('q') };
like($@, qr/Unsaved changes/, 'last view protects edits');
open my $saved, '<:raw', $first or die $!;
my $file = do { local $/; <$saved> };
close $saved or die $!;
is($file, "first\r\nsXecond\r\n", 'saved document retains CRLF');

$editor->ex("tabedit $second");
is($editor->{b}->line(0), 'Yfirst', 'duplicate tab shares text');
$editor->ex('undo');
is($editor->{b}->line(0), 'first', 'duplicate tab shares undo');
$editor->ex('redo');
$editor->ex('tabclose');
is($editor->{b}->line(0), 'Yfirst', 'closing one view keeps shared edits');
$editor->ex('tabnew');
ok(!defined($editor->{b}{path}), 'tabnew is unnamed');
$editor->key($_) for ("1", "g", "t");
is($editor->{b}{path}, $second, 'counted gt selects a tab by number');
$editor->ex('qa!');
ok($editor->{quit}, 'force quit all');
is(main::run('--batch','-p','-c','tabnext','-c','wq',$first,$second), 0,
    'startup opens multiple named tabs and starts at the first');
done_testing;
