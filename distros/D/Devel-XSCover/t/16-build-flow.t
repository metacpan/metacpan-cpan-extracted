use 5.020;
use strict;
use warnings;
use lib 't/lib';
use Test::More;
use File::Spec ();
use File::Temp ();
use XSCoverTest ();
use Devel::XSCover::Build ();

plan skip_all => 'fake scripts need a shell' if $^O eq 'MSWin32';
my $dir = File::Temp->newdir;
my %banner = (
    llvm   => 'Apple LLVM version 21.0.0',
    gcc14  => 'gcov (GCC) 14.4.0',
    debian => 'gcov (Debian 12.2.0-14) 12.2.0',
    gcc8   => 'gcov (GCC) 8.5.0',
    odd    => 'something else entirely',
);
my %script = map { $_ => XSCoverTest::fake_script($dir, "gcov-$_", "echo '$banner{$_}'") } keys %banner;
my $older = File::Spec->catdir($dir, 'older');
mkdir $older or die "$older: $!";
my %with = map { $_ => XSCoverTest::fake_script($older, $_, "echo 'gcov (GCC) 13.4.0'") } qw(gcov gcov-13 x86_64-w64-mingw32-gcov gcov.exe gcov-tool);
my %tool = map { $_ => XSCoverTest::fake_script($older, $_, 'exit 0') } qw(gcov-dump gcov-dump-13 x86_64-w64-mingw32-gcov-dump gcov-dump.exe);

is(Devel::XSCover::Build->new(gcov => $script{llvm}, silent => 1)->flow_kind, 'llvm', 'an LLVM gcov has the dump');
is(Devel::XSCover::Build->new(gcov => $script{gcc14}, silent => 1)->flow_kind, 'gcc', 'gcc 14 has the json');
is(Devel::XSCover::Build->new(gcov => $script{debian}, silent => 1)->flow_kind, '', 'a gcc before 14, its version after the vendor in a distribution banner, has no blocks in its json');
is(Devel::XSCover::Build->new(gcov => $script{gcc8}, silent => 1)->flow_kind, '', 'and without a gcov-dump beside it has no graph to give');
is(Devel::XSCover::Build->new(gcov => $with{gcov}, silent => 1)->flow_kind, 'dump', 'with one it has the dump');
for my $name (sort keys %tool) {
    (my $gcov = $name) =~ s/gcov-dump/gcov/;
    is_deeply(Devel::XSCover::Build->new(gcov => $with{$gcov}, silent => 1)->dump_command, [ $tool{$name} ], "the dump tool of $gcov is $name beside it");
}
is(Devel::XSCover::Build->new(gcov => $with{'gcov-tool'}, silent => 1)->dump_command, undef, 'a name that does not end as gcov does has none');
is(Devel::XSCover::Build->new(gcov => "$with{gcov} -x", silent => 1)->dump_command, undef, 'nor has a tool of several words');
is(Devel::XSCover::Build->new(gcov => $script{gcc8}, silent => 1)->dump_command, undef, 'nor one with no such file beside it');
chmod 0644, $tool{'gcov-dump-13'};
is(Devel::XSCover::Build->new(gcov => $with{'gcov-13'}, silent => 1)->dump_command, undef, 'nor one whose file cannot be run');
{
    local $ENV{PATH} = $older;
    is_deeply(Devel::XSCover::Build->new(gcov => 'gcov', silent => 1)->dump_command, [ $tool{'gcov-dump'} ], 'a bare name is looked for on the path');
    local $ENV{PATH} = "$dir";
    is(Devel::XSCover::Build->new(gcov => 'gcov', silent => 1)->dump_command, undef, 'and is none when the path has none');
}
my $given = Devel::XSCover::Build->new(gcov => $script{gcc8}, dump => ['my-dump'], silent => 1);
is_deeply($given->dump_command, ['my-dump'], 'the option overrides the detection');
is($given->flow_kind, 'dump', 'and gives the kind');
is(Devel::XSCover::Build->new(gcov => $script{odd}, silent => 1)->flow_kind, '', 'nor does an unknown tool');
is(Devel::XSCover::Build->new(gcov => $script{gcc8}, flow => 'gcc', silent => 1)->flow_kind, 'gcc', 'the option overrides the detection');
my $b = Devel::XSCover::Build->new(gcov => $script{llvm}, silent => 1);
$b->flow_kind;
is($b->flow_kind, 'llvm', 'and the answer is kept');

done_testing;
