#!/usr/bin/perl -w

# Tests that replace() inserts replacements as characters, so a UTF-8
# output is always well-formed: byte replacements are upgraded into a
# UTF-8 string, and a UTF-8 replacement upgrades a byte-string output.

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use Char::Replace;

sub check_out {
    my ( $got, $expect, $label ) = @_;
    is $got, $expect, "$label: characters";
    ok !utf8::is_utf8($got) || utf8::valid($got), "$label: well-formed UTF-8";
}

my $u = "\x{100}a\x{e9}a";    # UTF-8 input (contains U+0100)

{
    note "UTF-8 input, byte replacement >= 0x80";
    my @pv;  $pv[ ord 'a' ] = "\xF4";
    check_out( Char::Replace::replace( $u, \@pv ), "\x{100}\x{F4}\x{e9}\x{F4}", "single-byte PV (fast path)" );
    my @iv;  $iv[ ord 'a' ] = 0xE9;
    check_out( Char::Replace::replace( $u, \@iv ), "\x{100}\x{e9}\x{e9}\x{e9}", "IV 0xE9 (fast path)" );
    my @mpv; $mpv[ ord 'a' ] = "\xF4\xF5"; $mpv[ ord 'b' ] = 'BB';
    check_out( Char::Replace::replace( $u, \@mpv ), "\x{100}\x{F4}\x{F5}\x{e9}\x{F4}\x{F5}", "multi-byte PV (general path)" );
    my @giv; $giv[ ord 'a' ] = 0xE9; $giv[ ord 'b' ] = 'BB';
    check_out( Char::Replace::replace( $u, \@giv ), "\x{100}\x{e9}\x{e9}\x{e9}", "IV (general path)" );
    my @cb;  $cb[ ord 'a' ] = sub { "\xF4" };
    check_out( Char::Replace::replace( $u, \@cb ), "\x{100}\x{F4}\x{e9}\x{F4}", "callback result" );
    my $cm = Char::Replace::compile_map( \@iv );
    check_out( Char::Replace::replace( $u, $cm ), "\x{100}\x{e9}\x{e9}\x{e9}", "compiled map" );
    my ($l) = Char::Replace::replace_list( [$u], \@pv );
    check_out( $l, "\x{100}\x{F4}\x{e9}\x{F4}", "replace_list" );
}

{
    note "byte input, UTF-8 replacement";
    my $b = "a\xE9b";
    my @pv; $pv[ ord 'a' ] = "\x{263a}"; $pv[ 0xE9 ] = "\xE8";
    check_out( Char::Replace::replace( $b, \@pv ), "\x{263a}\x{E8}b", "UTF-8 PV, then a byte replacement" );
    my @keep; $keep[ ord 'b' ] = "\x{263a}";
    check_out( Char::Replace::replace( "\xE9b\xE9", \@keep ), "\x{E9}\x{263a}\x{E9}", "bytes before and after" );
    my @cb; $cb[ ord 'a' ] = sub { "\x{263a}" }; $cb[ ord 'b' ] = sub { undef };
    check_out( Char::Replace::replace( "ab\xE9", \@cb ), "\x{263a}b\x{E9}", "callback result" );
    my @ascii; $ascii[ ord 'a' ] = "XY"; utf8::upgrade( $ascii[ ord 'a' ] );
    my $r = Char::Replace::replace( "a\xE9", \@ascii );
    check_out( $r, "XY\xE9", "ASCII-only UTF-8 replacement" );
    ok !utf8::is_utf8($r), "ASCII-only UTF-8 replacement keeps a byte output";
}

{
    note "replace_inplace cannot widen a UTF-8 string";
    my @pv; $pv[ ord 'a' ] = "\xF4";
    my $s = $u;
    like dies { Char::Replace::replace_inplace( $s, \@pv ) },
        qr/^replace_inplace: map writes a byte >= 0x80 into a UTF-8 string/, "fast path croaks";
    is $s, $u, "string left unchanged";
    my @iv; $iv[ ord 'a' ] = 0xE9; $iv[ ord 'b' ] = sub { 1 };
    like dies { Char::Replace::replace_inplace( $s, \@iv ) },
        qr/^replace_inplace: map writes a byte >= 0x80 into a UTF-8 string/, "general path croaks";
    my $plain = "\x{100}bcd";
    is Char::Replace::replace_inplace( $plain, \@pv ), 0, "no byte hits the entry: no croak";
    my $bytes = "abc";
    is Char::Replace::replace_inplace( $bytes, \@pv ), 1, "byte string still accepts a high byte";
    is $bytes, "\xF4bc", "byte string updated";
}

done_testing;
