use strict;
use warnings;
use utf8;

use Test::More;
use XML::LibXML;
use XML::LibXML::MoreFunctions;

binmode (Test::More->builder->$_ (), ':utf8') for (qw (output failure_output todo_output));

my $xpc = 'XML::LibXML::XPathContext'->new ();
&XML::LibXML::MoreFunctions::registerFunctions ($xpc);

my $doc = 'XML::LibXML'->load_xml (string => << 'EOX');
<d xmlns:p="http://p"><n i="3">3</n><n i="1">-1.5</n><n i="3">3</n><n i="2">10</n><t>a</t><e/><e/></d>
EOX

sub check
{
  my ($xpath, $expect) = @_;
  # Without string, the result is a number of Perl, printed with more digits (0.119999999999999996)
  # if Perl uses long double or quadmath
  is ($xpc->findvalue ("string ($xpath)", $doc), $expect, $xpath);
}

sub fails
{
  my ($xpath, $re) = @_;
  eval { $xpc->findvalue ($xpath, $doc) };
  like ($@, $re, "$xpath fails");
}

&check (@$_)
for (
      ['count (distinct-values (//n))',              '3'],
      ['string-join (distinct-values (//n),",")',    '3,-1.5,10'],
      ['string-join (distinct-values (//@i),",")',   '3,1,2'],
      ['count (distinct-values (//e))',              '1'],
      ['count (distinct-values (//none))',           '0'],
      ['count (distinct-values (//namespace::*))',   '2'],
      ['count (distinct-values (//n)/@i)',           '3'],
      ['min (//n)',                                  '-1.5'],
      ['max (//n)',                                  '10'],
      ['avg (//n)',                                  '3.625'],
      ['min (//n | //t)',                            'NaN'],
      ['max (//n | //t)',                            'NaN'],
      ['avg (//n | //t)',                            'NaN'],
      ['min (//none)',                               'NaN'],
      ['avg (//none)',                               'NaN'],
      ['max (3)',                                    '3'],
      ['max (//@i)',                                 '3'],
      ['abs (-2.5)',                                 '2.5'],
      ['abs (//n[2])',                               '1.5'],
      ['abs ("x")',                                  'NaN'],
      ['abs (-1 div 0)',                             'Infinity'],
      ['round-half-to-even (0.5)',                   '0'],
      ['round-half-to-even (1.5)',                   '2'],
      ['round-half-to-even (2.5)',                   '2'],
      ['round-half-to-even (-2.5)',                  '-2'],
      ['round-half-to-even (3.567812,2)',            '3.57'],
      ['round-half-to-even (4.7564E-3,2)',           '0'],
      ['round-half-to-even (35612.25,-2)',           '35600'],
      ['round-half-to-even (250,-2)',                '200'],
      ['round-half-to-even (250.5,-2)',              '300'],
      ['round-half-to-even (-350,-2)',               '-400'],
      ['round-half-to-even (12,-400)',               '0'],
      ['round-half-to-even (0.125,2)',               '0.12'],
      ['round-half-to-even (0.1,5000)',              '0.1'],
      ['round-half-to-even ("x")',                   'NaN'],
      ['round-half-to-even (1 div 0,2)',             'Infinity'],
    );

&fails ('distinct-values ("a")', qr/Invalid type/);
&fails ($_, qr/number of arguments/) 
  for ('distinct-values ()', 'min ()', 'max (1,2)', 'avg ()', 'abs ()', 'round-half-to-even (1,2,3)');

&done_testing ();
