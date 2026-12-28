use strict;
use warnings;

use Test::More;
use Text::VCardFast;

# vcard2hash_c and vcard2hash_pp should read the same input the same way.
# Each case is parsed by both under several option sets and the results
# compared (a parse that dies compares as 'ERROR').  Where the two are
# known to differ, the case carries the reason and runs as a TODO test: it
# documents the difference, and reports "unexpectedly succeeded" once the
# two are brought into line.

my @optsets = (
  [],
  [multival => ['adr', 'n', 'org'], multiparam => ['type']],
  [barekeys => 1],
  [only_one => 1],
);

# reason key => why the two parsers differ there; none known right now
my %why = (
);

my $W = sub { "BEGIN:VCARD\r\n$_[0]\r\nEND:VCARD\r\n" };

# [name, input, reason key, optset indexes the reason applies to (default all)]
my @cases = (
  [basic          => $W->("FN:Joe")],
  [lowercase      => "begin:vcard\nfn:Joe\nend:vcard\n"],
  [group          => $W->("item1.EMAIL:a\@b")],
  [fold_space     => $W->("FN:Jo\r\n e")],
  [fold_tab       => $W->("FN:Jo\r\n\te")],
  [fold_in_name   => $W->("F\r\n N:Joe")],
  [fold_in_param  => $W->("EMAIL;TY\r\n PE=home:x")],
  [escapes        => $W->("NOTE:a\\nb\\,c\\;d\\\\e\\:f\\x")],
  [escape_N       => $W->("NOTE:a\\Nb")],
  [bs_fold        => $W->("NOTE:ab\\\r\n c")],
  [multival_n     => $W->("N:Doe;John;;Dr;\\;x")],
  [multival_comma => $W->("N:Doe,Jr;John")],
  [adr_empty      => $W->("ADR:;;;;;;")],
  [param_quoted   => $W->("EMAIL;TYPE=\"a,b\";TYPE=c:x")],
  [param_qcolon   => $W->("X;P=\"a:b;c\":v")],
  [param_caret    => $W->("X;P=a^nb^'c^^d^x:v")],
  [param_caretq   => $W->("X;P=\"a^nb^'c^^d\":v")],
  [param_bs       => $W->("X;P=a\\nb:v")],
  [param_empty    => $W->("X;P=:v")],
  [param_dupe     => $W->("X;P=a;P=b:v")],
  [param_case     => $W->("X;Type=Home:v")],
  [param_comma    => $W->("X;TYPE=a,b:v")],
  [value_colon    => $W->("URL:http://x:80/")],
  [value_empty    => $W->("NOTE:")],
  [name_ws        => $W->("FN :Joe")],
  [name_empty     => $W->(":Joe")],
  [cr_only        => "BEGIN:VCARD\rFN:x\rEND:VCARD\r"],
  [cr_only_fold   => "BEGIN:VCARD\rFN:x\r y\rEND:VCARD\r"],
  [two_cards      => $W->("FN:a") . $W->("FN:b")],
  [mismatched_end => "BEGIN:VCARD\nFN:x\nEND:VOTHER\n"],
  [end_case       => "BEGIN:VCARD\nFN:x\nend:vcard\n"],
  [end_case_i     => "BEGIN:VCARD\nBEGIN:vtimezone\nEND:VTIMEZONE\nEND:VCARD\n"],
  [unclosed       => "BEGIN:VCARD\nFN:x\n"],
  [stray_end      => "END:VCARD\n"],
  [begin_params   => "BEGIN;X=1:VCARD\nEND:VCARD\n"],
  [begin_ws       => "BEGIN :VCARD\nEND:VCARD\n"],
  [utf8           => $W->("FN:J\xc3\xb6e")],
  [zero_value     => "BEGIN:VCARD\nX:0\nEND:VCARD\n"],
  [dup_props      => $W->("X:1\r\nX:2")],
  [param_bare     => $W->("EMAIL;INTERNET;HOME:x")],
  [param_noval    => $W->("X;P:v")],
  [nul            => $W->("FN:a\0b")],
  [begin_group    => "g.BEGIN:VCARD\nEND:VCARD\n"],
  [end_group      => "BEGIN:VCARD\ng.END:VCARD\n"],
  [blank_lines    => "BEGIN:VCARD\n\n\nFN:x\n\nEND:VCARD\n"],
  [blank_between  => "BEGIN:VCARD\nFN:a\nEND:VCARD\n\nBEGIN:VCARD\nFN:b\nEND:VCARD\n"],
  [cr_in_fold     => "BEGIN:VCARD\nFN:a\n\r b\nEND:VCARD\n"],
  [cr_after_bs    => $W->("NOTE:a\\\r\rb")],
  [cr_after_caret => $W->("X;P=a^\r\rn:v")],
  [fold_after_bs  => $W->("NOTE:a\\\n\t\n\tb")],
  [fold_after_bs2 => $W->("N:a\\\n \n ;b")],
  [fold_after_car => $W->("X;P=\"a^\n \n n\":v")],
  [group_newline  => $W->("item.\nEMAIL:x")],
  [utf8_names     => do { my $s = $W->("X-CAF\x{c9};PAR\x{c9}=1;\x{e9}T\x{e9}:v\r\nitem\x{e9}.TEL:1"); utf8::upgrade($s); $s }],
  # only ASCII whitespace after a LF leaves open that CR ends the lines
  [unicode_ws     => do { my $s = "BEGIN:VCARD\n\n\x{a0}X:a\rb\n\n END:VCARD\n"; utf8::upgrade($s); $s }],
  [unicode_ls     => "BEGIN:VCARD\n\n\x{2028}X:a\rb\n\n END:VCARD\n"],
  [utf8_flagged   => do { my $s = $W->("FN:J\x{f6}e \x{263a}"); utf8::upgrade($s); $s }],

  [empty_card     => "BEGIN:VCARD\nEND:VCARD\n"],
  [nested         => "BEGIN:VCALENDAR\nBEGIN:VEVENT\nX:1\nEND:VEVENT\nEND:VCALENDAR\n"],
  [begin_empty    => "BEGIN:\nEND:\n"],
  [indented_prop  => "BEGIN:VCARD\n\n  FN:x\nEND:VCARD\n"],
  [empty          => ""],
  [ws_only        => " \n\t\n"],
  [bare_cr_in_val => "BEGIN:VCARD\nNOTE:a\rb\nEND:VCARD\n"],
  [mixed_eol      => "BEGIN:VCARD\r\nFN:x\nNOTE:y\rz\r\nEND:VCARD\n"],
  [trailing_bs    => $W->("NOTE:abc\\")],
  [no_colon       => $W->("FN")],
  [zero_line      => "BEGIN:VCARD\n0\nEND:VCARD\n"],
  [trailing_text  => $W->("FN:x") . "garbage\n"],
  [multigroup     => $W->("a.b.EMAIL:x")],
  [lead_ws        => "  BEGIN:VCARD\n\tFN:x\n END:VCARD\n"],
  [param_ws       => $W->("X; P = a :v")],
  [param_weird    => $W->("X;P\@Q=a:v")],
  [param_dot      => $W->("X;P.Q=a:v")],
  [param_eq_only  => $W->("X;=a:v")],
  [param_qmid     => $W->("X;P=a\"b\"c:v")],
  [param_bsq      => $W->("X;P=\"a\\\"b\":v")],
  [semicolon_name => $W->("X;:v")],
  [many_semis     => $W->("X;;;:v")],
  [props_toplevel => "FN:x\n"],
);

use Data::Dumper ();
sub canon { Data::Dumper->new([$_[0]])->Sortkeys(1)->Indent(0)->Useqq(1)->Dump }

sub parse {
  my ($impl, $in, @opts) = @_;
  local $SIG{__WARN__} = sub {};
  my $r = eval { Text::VCardFast->can($impl)->($in, @opts) };
  return $r // 'ERROR';
}

for my $case (@cases) {
  my ($name, $in, $reason, $only) = @$case;
  my %todo = map { $_ => 1 } @{ $only // [0 .. $#optsets] };
  for my $i (0 .. $#optsets) {
    my $opts = $optsets[$i];
    my $label = "$name (" . join(' ', map { ref $_ ? "[@$_]" : $_ } @$opts) . ")";
    my $c = parse('vcard2hash_c', $in, @$opts);
    my $p = parse('vcard2hash_pp', $in, @$opts);
    if ($reason && $todo{$i}) {
      local $TODO = $why{$reason};
      is_deeply($p, $c, $label);
    }
    else {
      is_deeply($p, $c, $label);
    }
  }
}

# Random inputs built from fragments of the grammar, with a fixed seed so
# a failure can be reproduced.  One test per option set, naming the first
# input on which the two parsers disagree.
{
  my @frag = ("BEGIN:VCARD", "END:VCARD", "BEGIN:X", "END:X", "FN", "N", "ADR",
              "item.", "TYPE", ";", ":", "=", ",", "\"", "\\", "^", "^n", "^'",
              "\\n", "\r\n", "\n", "\r", " ", "\t", "\r\n ", "\n\t", "a", "b",
              "0", "\xc3\xb6", ".", "\0");
  srand($ENV{CONSISTENCY_SEED} // 20261206);
  my @inputs;
  for (1 .. ($ENV{CONSISTENCY_COUNT} // 5000)) {
    my $s = "BEGIN:VCARD\r\n";
    $s .= $frag[rand @frag] for 1 .. 1 + int rand 12;
    $s .= "\r\nEND:VCARD\r\n";
    # half of them as character strings, where names become UTF-8 keys
    utf8::upgrade($s) if @inputs % 2;
    push @inputs, $s;
  }
  for my $opts (@optsets) {
    my $label = "fuzz (" . join(' ', map { ref $_ ? "[@$_]" : $_ } @$opts) . ")";
    my $bad;
    for my $in (@inputs) {
      my $c = parse('vcard2hash_c', $in, @$opts);
      my $p = parse('vcard2hash_pp', $in, @$opts);
      next if canon($p) eq canon($c);
      $bad = $in;
      last;
    }
    ok(!defined $bad, $label)
      or diag "first difference on: " . Data::Dumper->new([$bad])->Terse(1)->Useqq(1)->Dump;
  }
}

done_testing;
