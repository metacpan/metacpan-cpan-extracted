#!/usr/bin/perl
# Corrections to the drafter's output for this repo:
#  - t/uuid.t's one outer subtest is named by a variable; call it "each backend".
#  - In Test2/Util/UUID.pm, looks_like_uuid's docs are its own =item only; the
#    other EXPORTS items document closures, so they stay in the EXPORTS section.
use strict; use warnings; use JSON::PP;
my $json = JSON::PP->new->pretty->canonical->utf8;
my $dir = 'reviews/breakdowns';
my %seen; my %only = map { ($_ => 1) } @ARGV;
for my $c ('a4ad0a78ea304f4d2ed862a6f8b059d1372b2149', split /\n/, `git rev-list a4ad0a78ea..uuid7`) {
    for my $path ('t/uuid.t', 'lib/Test2/Util/UUID.pm') {
        chomp(my $blob = `git rev-parse $c:$path 2>/dev/null`);
        next if !$blob || $seen{$blob}++ || (%only && !$only{$blob});
        my $f = "$dir/$blob.json";
        next unless -e $f;
        my $d = $json->decode(do { local $/; open my $h, '<', $f or die; <$h> });
        if ($path eq 't/uuid.t') {
            $_->{name} = 'each backend' for grep { $_->{name} eq '$backend' } @$d;
        } else {
            my @l = split /\n/, `git cat-file -p $blob`;
            my ($s, $e);
            for my $i (0 .. $#l) {
                if (!defined $s && $l[$i] =~ /^=item .*looks_like_uuid\(/) { $s = $i + 1; next }
                if (defined $s && $l[$i] =~ /^=(item|back|head)/) { $e = $i; last }
            }
            my ($lk) = grep { $_->{name} eq 'looks_like_uuid' } @$d;
            my ($ex) = grep { $_->{name} eq 'EXPORTS' } @$d;
            my $old_end = $lk->{doc_lines}[-1][1];
            $lk->{doc_lines} = [[$s, $e]];
            my $ex_start = $ex->{doc_lines}[0][0];
            $ex->{doc_lines} = [[$ex_start, $s - 1], ($e < $old_end ? [$e + 1, $old_end] : ())];
        }
        open my $h, '>', "$f.tmp" or die; print $h $json->encode($d); close $h; rename "$f.tmp", $f or die;
        print "fixed $path $blob\n";
    }
}
