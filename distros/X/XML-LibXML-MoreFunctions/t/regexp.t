use strict;
use warnings;
use utf8;

use Test::More;
use XML::LibXML;
use XML::LibXML::MoreFunctions;

binmode (Test::More->builder->$_ (), ':utf8') for (qw (output failure_output todo_output));

my $xpc = 'XML::LibXML::XPathContext'->new ();
&XML::LibXML::MoreFunctions::registerFunctions ($xpc);

my $doc = 'XML::LibXML'->load_xml (string => '<d><a>x1</a><a>y2</a></d>');

sub check
{
  my ($xpath, $expect) = @_;
  is ($xpc->findvalue ($xpath, $doc), $expect, $xpath);
}

sub fails
{
  my ($xpath, $re) = @_;
  eval { $xpc->findvalue ($xpath, $doc) };
  like ($@, $re, "$xpath fails");
}

# matches

my @match =
(
  ['"abracadabra","bra"',          'true'],
  ['"abracadabra","^a.*a$"',       'true'],
  ['"abracadabra","^bra"',         'false'],
  ['//a,"^x\d$"',                  'true'],
  ['//none,"^$"',                  'true'],
  ['"ABC","abc"',                  'false'],
  ['"ABC","abc","i"',              'true'],
  ['"ÉTÉ","été","i"',              'true'],
  ['"a&#10;b","a.b"',              'false'],
  ['"a&#10;b","a.b","s"',          'true'],
  ['"a&#10;b","^b$"',              'false'],
  ['"a&#10;b","^b$","m"',          'true'],
  ['"a&#10;","a$"',                'false'],
  ['"ab","a b","x"',               'true'],
  ['"a b","a[ ]b","x"',            'true'],
  ['"a.b","a.b","q"',              'true'],
  ['"axb","a.b","q"',              'false'],
  ['"_","\w"',                     'false'],
  ['"é","^\w$"',                   'true'],
  ['"_a-1","^\i\c*$"',             'true'],
  ['"1a","^\i\c*$"',               'false'],
  ['"b","^[a-z-[aeiou]]$"',        'true'],
  ['"e","^[a-z-[aeiou]]$"',        'false'],
  ['"e","^[^a-c-[x-z]]$"',         'true'],
  ['"x","^[^a-c-[x-z]]$"',         'false'],
  ['"λ","^\p{IsGreek}$"',          'true'],
  ['"a","^\P{IsBasicLatin}$"',     'false'],
  ['"a","\p{Lu}","i"',             'false'],
  ['"a","[\p{Lu}]","i"',           'false'],
  ['"a","[\p{Lu}A]","i"',          'true'],
  ['"a","[^\p{Lu}]","i"',          'true'],
  ['"abab","^(ab)\1$"',            'true'],
  ['"aa1","^(a)\11$"',             'true'],
  ['"cc","^(a)?c\1c$"',              'true'],
  ['"b","^(?:(a)|b)\1$"',           'true'],
  ['"a","^(?:(a)|b)\1$"',           'false'],
  ['"a@b.org $x","@b\.org \$x"',   'true'],
  ['"-","[a-]"',                   'true'],
);

$_->[0] =~ s/&#10;/\n/g for (@match);

&check ("matches ($_->[0])", $_->[1]) for (@match);

for my $re ('(', 'a)', '[a', '[]', 'a**', 'a*+', '*a', '{2}', '(+a)', 'a|{1,}', '(?:*)', 'a{2', 'a}', ']', '\b', '\A', '(?=a)', '(?{ die })', '(?i)a', 
            '\1', '(a)\2', '[[:alpha:]]', '[z-a]', '\p{Foo}', '\p{IsFoo}', 'a\\')
  {
    &fails ("matches ('abc','$re')", qr/invalid regular expression/);
  }

&fails ('matches ("a","a","z")', qr/invalid flags "z"/);
&fails ('matches ("a")', qr/number of arguments/);
&fails ('matches ("a","a","","")', qr/number of arguments/);

# replace; first examples are from the standard

my @replace =
(
  ['"abracadabra","bra","*"',               'a*cada*'],
  ['"abracadabra","a.*a","*"',              '*'],
  ['"abracadabra","a.*?a","*"',             '*c*bra'],
  ['"abracadabra","a",""',                  'brcdbr'],
  ['"abracadabra","a(.)","a$1$1"',          'abbraccaddabbra'],
  ['"AAAA","A+","b"',                       'b'],
  ['"AAAA","A+?","b"',                      'bbbb'],
  ['"darted","^(.*?)d(.*)$","$1c$2"',       'carted'],
  ['"abcd","(ab)|(a)","[1=$1][2=$2]"',      '[1=ab][2=]cd'],
  ['"abc","b","[$0]"',                      'a[b]c'],
  ['"abc","(b)","$12"',                     'ab2c'],
  ['"abc","b","\$\\\\"',                    'a$\\c'],
  ['"a.c",".","$1\","q"',                   'a$1\\c'],
  ['"Été","É","e","i"',                     'ete'],
  ['"abc","b","/"',                         'a/c'],
  ['//a,"\d","é"',                          'xé'],
);

&check ("replace ($_->[0])", $_->[1]) for (@replace);

&fails ('replace ("abc","x*","y")', qr/matches the empty string/);
&fails ('replace ("abc","b","$")', qr/invalid replacement string/);
&fails ('replace ("abc","b","\x")', qr/invalid replacement string/);
&fails ('replace ("abc","b")', qr/number of arguments/);

# State of the caller

{
  local $_ = 'topic';
  eval { die ("before\n") };
  'xyz' =~ m/(y)/;
  $xpc->findvalue ('replace ("abc","(b)","x")', $doc);
  is ("$_ $1", 'topic y', 'variables of the caller are preserved');
}

is (scalar (my @n = $xpc->findnodes ('//a[matches (.,"\d")]', $doc)), 2, 'matches in a predicate');

&done_testing ();
