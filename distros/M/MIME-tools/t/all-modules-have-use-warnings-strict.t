use strict;
use Test::More;
use File::Find;

my @PMS=();

sub ispm {
        return unless $_ =~ /\.pm$/;
        push(@PMS, $File::Find::name);
}

sub has_use_strict_warnings {
        my ($fname) = @_;
        open(IN, "<$fname") or return 0;
        my $seen_package = 0;
        my $seen_warnings = 0;
        my $seen_strict = 0;
        my $in_pod = 0;
        while(<IN>) {
                chomp;
                if ($in_pod) {
                        next unless /^\s*=cut/;
                        $in_pod = 0;
                        next;
                }
                if (/^\s*=[a-z0-9]+/ && !/^\s*=cut/) {
                        $in_pod = 1;
                        next;
                }
                if (/^\s*package/) {
                        if ($seen_package) {
                                return 0 if (!$seen_warnings || !$seen_strict);
                        }
                        $seen_package = 1;
                        $seen_warnings = 0;
                        $seen_strict = 0;
                } elsif (/^\s*use\s+strict/) {
                        $seen_strict = 1;
                } elsif (/^\s*use\s+warnings/) {
                        $seen_warnings = 1;
                }
        }
        close(IN);
        return 0 if (!$seen_warnings || !$seen_strict);
        return 1;
}

find(\&ispm, 'lib');

plan tests => scalar(@PMS);

foreach my $pm (@PMS) {
        ok(has_use_strict_warnings($pm), "$pm has 'use strict' and 'use warnings'")
}

