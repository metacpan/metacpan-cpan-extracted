#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Picture::Lock;

# The locked files that ship, one of every kind there is besides the one of
# Phase 12, which t/50-lock.t holds. Each was made once, with nothing drawn,
# and is kept. A build is held to them two ways: it must open each of them
# to what was locked, and given the same parts it must write the same bytes.

plan skip_all => 'this build cannot lock a directory' unless Picture::Lock::_container_supported();
plan skip_all => 'written for the disk of a POSIX system: t/57-windows.t is what Windows runs' if $^O eq 'MSWin32';

require './t/kept-kinds.pl';

$Picture::Lock::MEMORY        = 8192;
$Picture::Lock::PASSES        = 1;
$Picture::Lock::MEMORY_INSIDE = 8192;

my %long = (
    't/data/locked-file.piclock'          => 595,
    't/data/locked-bytes.piclock'         => 379,
    't/data/locked-set.piclock'           => 779,
    't/data/locked-inside.piclock'        => 1002,
    't/data/locked-inside-phrase.piclock' => 432,
    't/data/locked-named.piclock'         => 611,
);

for my $case (kept_kinds()) {
    my ($name, $file) = @$case{qw(name file)};
    my $kept = kept_slurp($file);
    is(length $kept, $long{$file}, "$name: the locked file that ships is $long{$file} bytes");

    my $info = Picture::Lock->info($file);
    is(join(' ', "holds $info->{holds}", "inside $info->{inside}", map { join '/', grep { defined } @$_{qw(clicks radius length)} } @{ $info->{pictures} }),
        join(' ', "holds $case->{holds}", "inside $case->{inside}", map { join '/', @$_ } @{ $case->{pictures} }),
        "$name: it says what it holds, where its pictures are, and what each takes");
    is(join(' ', @$info{qw(version memory passes lanes)}), '1 8192 1 1', "$name: and what it was made with");

    my $dir = File::Temp::tempdir(CLEANUP => 1);
    if ($case->{holds} eq 'directory') {
        Picture::Lock->unlock(from => $file, to => "$dir/back", @{ $case->{opens} });
        is_deeply({ map { $_ => kept_slurp("$dir/back/$_") } keys %{ $case->{tree} } }, $case->{tree}, "$name: it unlocks to the tree that was locked");
        is(join(' ', map { sprintf '%04o at %d', (stat "$dir/back$_")[2] & 07777, (stat "$dir/back$_")[9] } '', '/sub', '/sub/deep.txt'),
            '0755 at 1700000000 0700 at 1700000002 0600 at 1700000003', "$name: with every mode and time");
    }
    elsif ($case->{holds} eq 'file') {
        Picture::Lock->unlock(from => $file, to => "$dir/back", @{ $case->{opens} });
        ok(kept_slurp("$dir/back") eq $case->{bytes}, "$name: it unlocks to the file that was locked");
        is(join(' ', sprintf('%04o', (stat "$dir/back")[2] & 07777), (stat "$dir/back")[9]), sprintf('%04o %d', @$case{qw(mode mtime)}), "$name: with its mode and its time");
        is($info->{named}, defined $case->{kept_name} ? 1 : 0, "$name: it says whether it keeps the name of the file");
        if (defined $case->{kept_name}) {
            mkdir "$dir/into" or die "cannot make $dir/into: $!";
            is(Picture::Lock->unlock(from => $file, to => "$dir/into", @{ $case->{opens} })->{to}, "$dir/into/$case->{kept_name}", "$name: into a directory it is made under the name it kept");
            ok(kept_slurp("$dir/into/$case->{kept_name}") eq $case->{bytes}, "$name: and is the file that was locked");
        }
        else {
            is(Picture::Lock->list(from => $file, @{ $case->{opens} })->[0]{path}, '', "$name: and is listed by no name");
        }
    }
    else {
        ok(Picture::Lock->unlock(from => $file, @{ $case->{opens} }) eq $case->{bytes}, "$name: it unlocks to the bytes that were locked");
        ok(Picture::Lock->unlock(locked => $kept, @{ $case->{opens} }) eq $case->{bytes}, "$name: from memory as from the file");
    }
    is_deeply([ Picture::Lock->pictures($file) ], $case->{inside_bytes} // [], "$name: it gives out the pictures it has inside it, and no others");

    my @other = @{ $case->{opens} };
    for my $at (grep { $other[$_] eq 'clicks' } 0 .. $#other) {
        $other[ $at + 1 ] = [ reverse @{ $other[ $at + 1 ] } ];
    }
    @other = (pictures => [ reverse @{ $other[1] } ]) if $other[0] eq 'pictures';
    ok(!eval { Picture::Lock->verify(from => $file, @other); 1 }, "$name: and does not open with its clicks, or its pictures, the other way round");

    ok($case->{made}->(File::Temp::tempdir(CLEANUP => 1)) eq $kept, "$name: made again from the same parts, with nothing drawn, it is the same bytes");
}

done_testing;
