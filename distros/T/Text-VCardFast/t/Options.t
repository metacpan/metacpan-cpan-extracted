use strict;
use warnings;

use File::Temp;
use Test::More;
use Text::VCardFast;

# Options the caller gets wrong must not crash the process.  Each is run
# in a child perl, so a crash shows up as a failed test, not a dead run.

my $card = "BEGIN:VCARD\nN:a;b\nEND:VCARD\n";

my %opts = (
  'multival not a ref'    => 'multival => 1',
  'multival sparse array' => 'multival => do { my @a; $a[2] = "n"; \@a }',
  'multival hash ref'     => 'multival => {}',
  'multiparam not a ref'  => 'multiparam => "type"',
  'multiparam sparse'     => 'multiparam => [undef, "type"]',
);

for my $name (sort keys %opts) {
  my $code = "use Text::VCardFast; "
           . "Text::VCardFast::vcard2hash(qq{$card}, $opts{$name}); exit 0";
  # (a file, not -e: Windows would split the code at its quotes)
  my $script = File::Temp->new;
  print $script $code;
  close $script;
  system($^X, (map { "-I$_" } @INC), $script->filename);
  is($?, 0, "$name: no crash");
}

# a sparse list still uses the entries that are there
my @multival;
$multival[2] = 'n';
my $hash = Text::VCardFast::vcard2hash($card, multival => \@multival);
is_deeply($hash->{objects}[0]{properties}{n}[0]{values}, ['a', 'b'], 'sparse multival still applies');

# An option can be an object whose truth is worked out by Perl code: the
# input is read after that has run, so code that changes it is safe.
{
  package ChangesInput;
  our $Input;
  use overload bool => sub { $Input = "BEGIN:B\rEND:B\r" . ("\r" x 100_000); 1 }, fallback => 1;
}
for my $opt (qw(only_one barekeys)) {
  # (lines ending in CR, built up in place: otherwise perl shares the
  # buffer, which keeps the old one alive)
  $ChangesInput::Input = '';
  $ChangesInput::Input .= "BEGIN:A\rX:" . ("x" x 5000);
  $ChangesInput::Input .= "\rEND:A\r";
  my $got = eval { Text::VCardFast::vcard2hash($ChangesInput::Input, $opt => bless({}, 'ChangesInput')) };
  is($got && $got->{objects}[0]{type}, 'b', "$opt changes the input: the new input is read") or diag $@;
}

# A name in multival or multiparam is compared as a string, however perl
# stores it, and wherever it comes from.
{
  package TiedList;
  require Tie::Array;
  our @ISA = 'Tie::StdArray';
}
{
  package Stringy;
  use overload '""' => sub { ${$_[0]} }, fallback => 1;
}
for my $impl (qw(vcard2hash_c vcard2hash_pp)) {
  my $parse = Text::VCardFast->can($impl);
  my $latin1 = "caf\xe9";
  my $flagged = $latin1;
  utf8::upgrade($flagged);
  my $octets = $latin1;
  utf8::encode($octets);
  my %in = (
    characters => ["BEGIN:V\nCAF\xe9;CAF\xe9=c,d:a;b\nEND:V\n", $latin1],
    octets     => ["BEGIN:V\nCAF\xc3\xa9;CAF\xc3\xa9=c,d:a;b\nEND:V\n", $octets],
  );
  utf8::upgrade($in{characters}[0]);
  for my $form (sort keys %in) {
    my ($text, $name) = @{$in{$form}};
    for ([Latin1 => $latin1], ['UTF-8' => $flagged], [octets => $octets], [wide => "\x{263a}"]) {
      my ($stored, $opt) = @$_;
      my ($prop) = values %{$parse->($text, multival => [$opt], multiparam => [$opt])->{objects}[0]{properties}};
      my $split = $opt eq $name;
      is_deeply([$prop->[0]{values}, $prop->[0]{params}{$name}],
        [$split ? ['a', 'b'] : undef, $split ? ['c', 'd'] : ['c,d']],
        "$impl: $form, name as $stored: " . ($split ? 'split' : 'not split'));
    }
  }

  tie my @tied, 'TiedList';
  @tied = ('n');
  my $n = 'n';
  for ([tied => \@tied], [object => [bless \$n, 'Stringy']]) {
    my ($kind, $opt) = @$_;
    is_deeply($parse->($card, multival => $opt)->{objects}[0]{properties}{n}[0]{values}, ['a', 'b'], "$impl: $kind name used");
  }

  # the input can be an object too
  my $text = "BEGIN:V\nFN:\x{263a}\nEND:V\n";
  is($parse->(bless \$text, 'Stringy')->{objects}[0]{properties}{fn}[0]{value}, "\x{263a}", "$impl: characters from an object");
}

done_testing;
