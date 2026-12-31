use strict;
use warnings;
use utf8;

use Test::More;
use XML::LibXML;
use XML::LibXML::MoreFunctions;

binmode (Test::More->builder->$_ (), ':utf8') for (qw (output failure_output todo_output));

my $xpc = 'XML::LibXML::XPathContext'->new ();
&XML::LibXML::MoreFunctions::registerFunctions ($xpc);

my $doc = 'XML::LibXML'->load_xml (string => '<d><a class=" note  big"/><a class="notes"/><b class="x&#9;y"/></d>');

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

&check (@$_)
for (
      ['lower-case ("ABc!D")',                        'abc!d'],
      ['lower-case ("ÉΛ")',                           'éλ'],
      ['upper-case ("abCd0")',                        'ABCD0'],
      ['upper-case ("éß")',                           'ÉSS'],
      ['upper-case (//none)',                         ''],
      ['compare ("abc","abc")',                       '0'],
      ['compare ("abc","abd")',                       '-1'],
      ['compare ("b","abc")',                         '1'],
      ['compare ("ab","abc")',                        '-1'],
      ['compare ("2026-12-30","2027-01-01")',         '-1'],
      ['compare ("�","𐀀")',            '-1'],
      ['compare (//none,"a")',                        '-1'],
      ['contains-token (//@class,"note")',            'true'],
      ['contains-token (//@class,"notes")',           'true'],
      ['contains-token (//@class," big ")',           'true'],
      ['contains-token (//@class,"y")',               'true'],
      ['contains-token (//@class,"not")',             'false'],
      ['contains-token (//@class,"note  big")',       'false'],
      ['contains-token (//@class,"")',                'false'],
      ['contains-token (//none,"a")',                 'false'],
      ['contains-token ("red green blue","green")',   'true'],
      ['contains-token (123,"123")',                  'true'],
      ['count (//*[contains-token (@class,"note")])', '1'],
    );

&fails ($_, qr/number of arguments/) 
  for ('lower-case ()', 'upper-case ("a","b")', 'compare ("a")', 'contains-token ("a")');

&done_testing ();
