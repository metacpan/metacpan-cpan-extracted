use strict;
use warnings;
use Test::More;
use Cwd qw(getcwd);
use File::Temp qw(tempdir);
use Data::TimingWheel::Shared;

my $cwd = getcwd();
END { chdir $cwd if defined $cwd }
my $dir = tempdir(CLEANUP => 1);
mkdir "$dir/a" or die $!;
mkdir "$dir/b" or die $!;

for my $reopen (0, 1) {
    chdir "$dir/a" or die $!;
    my $tw = Data::TimingWheel::Shared->new('wheel.tw', 8, 1);
    if ($reopen) {
        undef $tw;
        $tw = Data::TimingWheel::Shared->new('wheel.tw', 1, 1);
    }
    is $tw->path, 'wheel.tw', 'path preserves the constructor argument';
    chdir "$dir/b" or die $!;
    open my $fh, '>', 'wheel.tw' or die $!;
    print {$fh} 'unrelated' or die $!;
    close $fh or die $!;
    $tw->unlink;
    ok !-e "$dir/a/wheel.tw", 'unlink removes the backing file after chdir';
    ok -e 'wheel.tw', 'unlink preserves the same name in the new directory';
    ok eval { $tw->unlink; 1 }, 'unlink of the removed backing file stays harmless';
    $tw->add(1, 42);
    is_deeply [$tw->advance], [42], 'unlinked mapping stays usable';
}
chdir $cwd or die $!;

{
    package Local::CountFetch;
    sub TIESCALAR { my ($class, $value) = @_; bless { value => $value, fetches => 0 }, $class }
    sub FETCH { $_[0]{fetches}++; $_[0]{value} }
}

{
    my $file = "$dir/tied.tw";
    my $counter = tie my $path, 'Local::CountFetch', $file;
    my $mode_counter = tie my $mode, 'Local::CountFetch', 0600;
    my $w = Data::TimingWheel::Shared->new($path, 8, 1, $mode);
    is $counter->{fetches}, 1, 'new fetches a tied path once';
    is $mode_counter->{fetches}, 1, 'new fetches a tied mode once';
    undef $w;
    $counter->{fetches} = 0;
    Data::TimingWheel::Shared->unlink($path);
    is $counter->{fetches}, 1, 'class unlink fetches a tied path once';
    ok !-e $file, 'class unlink removes the tied path';
    my $name_counter = tie my $name, 'Local::CountFetch', 'tied';
    my $m = Data::TimingWheel::Shared->new_memfd($name, 8, 1);
    is $name_counter->{fetches}, 1, 'new_memfd fetches a tied name once';
}

done_testing;
