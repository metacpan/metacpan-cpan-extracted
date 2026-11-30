#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Find ();
use File::Spec ();
use Pod::Checker ();

my @files;
File::Find::find(sub { push @files, $File::Find::name if -f && /\.(?:pm|pod)\z/ }, 'lib');
File::Find::find(sub { push @files, $File::Find::name if -f }, 'bin') if -d 'bin';
@files = sort @files;

ok(scalar @files, 'there are files to check');

for my $file (@files) {
    open my $fh, '<', $file or die "cannot read $file: $!";
    my @lines = <$fh>;
    close $fh;

    my ($end) = grep { $lines[$_] =~ /^__END__/ } 0 .. $#lines;
    my @code  = $file =~ /\.pod\z/ ? () : @lines[0 .. ($end // $#lines)];
    my @pod   = $file =~ /\.pod\z/ ? @lines : defined $end ? @lines[$end + 1 .. $#lines] : ();

    my @comments = grep { $code[$_] =~ /(?:^|\s)#/ && $code[$_] !~ /^#!/ } 0 .. $#code;
    is(scalar @comments, 0, "$file has no # comments")
        or diag 'lines ' . join ', ', map { $_ + 1 } @comments;

    my @interleaved = grep { $code[$_] =~ /^=\w/ } 0 .. $#code;
    is(scalar @interleaved, 0, "$file keeps its POD after __END__")
        or diag 'lines ' . join ', ', map { $_ + 1 } @interleaved;

    my (@dashes, @semicolons);
    for my $i (0 .. $#pod) {
        my $line = $pod[$i];
        next if $line =~ /^\s/;
        push @dashes, $i if $line =~ /\x{e2}\x{80}\x{94}/;
        (my $prose = $line) =~ s/[A-Z]<[^>]*>//g;
        push @semicolons, $i if $prose =~ /;/;
    }
    my $base = defined $end ? $end + 2 : 1;
    is(scalar @dashes, 0, "$file has no em dash in its POD")
        or diag 'lines ' . join ', ', map { $_ + $base } @dashes;
    is(scalar @semicolons, 0, "$file has no semicolon in its POD prose")
        or diag 'lines ' . join ', ', map { $_ + $base } @semicolons;

    my $checker = Pod::Checker->new(-quiet => 1);
    open my $null, '>', File::Spec->devnull or die $!;
    $checker->parse_from_file($file, $null);
    is($checker->num_errors, 0, "$file has no POD errors");
}

done_testing;
