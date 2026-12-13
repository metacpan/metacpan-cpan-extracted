#!/usr/bin/perl -w
# Two faults reported against 0.36 (CPAN, 2026-12-10), siblings of the
# split_tag_list trim fixed in 0.35 (CVE-2026-129848):
#
#  1. CVE-2026-130878: Signature::_parse_sig_item matched an s= item with
#     lazy captures followed by FWS, quadratic in one run of FWS.
#  2. CVE-2026-130879: Key::_leading_v read a TXT record's v= the same
#     way, on records any signer's zone can serve.
#
# Same class, found in the sweep that followed: trims written as one
# alternation (s/\A\s+|\s+\z//g) and Reflector::_addr_domain.
#
# Each is linear now. These pin that the new code reads every input as
# the old regexes did, small runs included; no wall-clock checks (they
# flake on a loaded host), the timing was measured once by hand.
use 5.020;
use strict;
use warnings;
use Test::More;
use lib 'lib';
use Mail::DKIM2::Signature;
use Mail::DKIM2::Key;
use Mail::DKIM2::Util qw(trim_wsp);
use Mail::DKIM2::Reflector;

# Every string up to length 4 over an alphabet with each kind of WSP and
# each delimiter the parsers care about, plus the reported shapes.
sub strings {
    my (@alpha) = @_;
    my @all = ('');
    my @prev = ('');
    for (1 .. 4) {
        @prev = map { my $p = $_; map { "$p$_" } @alpha } @prev;
        push @all, @prev;
    }
    return @all;
}

# --- 1: _parse_sig_item ---------------------------------------------
my $FWS = qr/[ \t\r\n]*/;
sub old_sig_item {
    my ($part) = @_;
    my ($sel, $alg, $val) = $part =~ /\A$FWS([^:]*?)$FWS:$FWS([^:]*?)$FWS:(.*)\z/s;
    return ([split(/:/, Mail::DKIM2::Signature::_strip_fws($part), 3)], 0) unless defined $val;
    my $ok = $sel =~ /\A[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*\z/
          && $alg =~ /\A[A-Za-z0-9_-]+\z/;
    return ([$sel, $alg, Mail::DKIM2::Signature::_strip_fws($val)], $ok);
}
{
    my @in = (strings('a', ' ', "\t", "\r\n", ':', '.'),
              's' . ("\r\n " x 50) . ':b', 's' . ("\r\n " x 50) . ':b:c',
              " sel1 : ed25519-sha256 : AB C= ", 'a.b:rsa-sha256:x:y');
    my $bad = 0;
    for my $p (@in) {
        my @got  = Mail::DKIM2::Signature::_parse_sig_item($p);
        my @want = old_sig_item($p);
        next if Test::More::eq_array([$got[0], !!$got[1]], [$want[0], !!$want[1]]);
        $bad++;
        diag explain { in => $p, got => \@got, want => \@want } if $bad < 5;
    }
    is($bad, 0, '_parse_sig_item reads ' . scalar(@in) . ' items as the old match did');
}

# --- 2: _leading_v --------------------------------------------------
sub old_leading_v {
    my ($txt) = @_;
    return unless defined $txt;
    $txt =~ /\A[ \t\r\n]*v[ \t\r\n]*=[ \t\r\n]*([^;]*?)[ \t\r\n]*(?:;|\z)/ or return;
    return $1;
}
{
    my @in = (map({ "v=$_" } strings('a', ' ', "\t", "\n", ';', '=')),
              strings('v', ' ', '=', ';', 'D'),
              'v=a' . (' ' x 50) . 'x', 'v=a' . (' ' x 50) . ';',
              " v = DKIM1 ; k=ed25519", "v=DKIM1", "k=rsa; v=DKIM1");
    my $bad = 0;
    for my $t (@in) {
        my $got  = Mail::DKIM2::Key::_leading_v($t);
        my $want = old_leading_v($t);
        next if (defined $got ? "d$got" : 'u') eq (defined $want ? "d$want" : 'u');
        $bad++;
        diag explain { in => $t, got => $got, want => $want } if $bad < 5;
    }
    is($bad, 0, '_leading_v reads ' . scalar(@in) . ' records as the old match did');
    is_deeply([Mail::DKIM2::Key::key_records("v=DKIM1  ; p=x", "v=DKIM2", "p=y")],
              ["v=DKIM1  ; p=x", "p=y"], 'key_records sorts on v= as before');
    is(Mail::DKIM2::Key::domain_policy('v=a' . (' ' x 20000) . 'x'), 'open',
       'domain_policy: an unterminated v= that is not DKIM1 is no policy');
}

# --- the sweep ------------------------------------------------------
{
    my @in = strings('a', ' ', "\t", "\n", "\r");
    my $bad = 0;
    for my $s (@in, undef) {
        my $want = defined $s ? $s =~ s/\A[ \t\r\n]+|[ \t\r\n]+\z//gr : undef;
        $bad++ unless (trim_wsp($s) // "\0undef") eq ($want // "\0undef");
    }
    is($bad, 0, 'trim_wsp trims as the one-alternation form did');
}
sub old_addr_domain { my ($a) = @_; $a =~ /\@([^>]+?)>?\s*$/ ? $1 : $a }
{
    my @in = (strings('a', '@', '>', ' ', "\n"),
              'Sender <a@b.example>', 'a@b' . (' ' x 50) . 'c', 'x>y@z>');
    my $bad = 0;
    for my $a (@in) {
        my $got  = Mail::DKIM2::Reflector::_addr_domain($a);
        my $want = old_addr_domain($a);
        next if $got eq $want;
        $bad++;
        diag explain { in => $a, got => $got, want => $want } if $bad < 5;
    }
    is($bad, 0, '_addr_domain reads ' . scalar(@in) . ' addresses as the old match did');
}

done_testing;
