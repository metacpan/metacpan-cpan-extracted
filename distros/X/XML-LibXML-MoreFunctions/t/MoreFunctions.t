use strict;
use warnings;
use utf8;

use Test::More;
use XML::LibXML;

BEGIN { use_ok ('XML::LibXML::MoreFunctions') };

my $xpc = 'XML::LibXML::XPathContext'->new ();
$xpc->registerNs (f => 'http://fxtran.net/#syntax');

&XML::LibXML::MoreFunctions::registerFunctions ($xpc);

my $doc = 'XML::LibXML'->load_xml (string => << 'EOX');
<doc xmlns:p="http://p"><a-stmt i="1" xml:id="q">x</a-stmt><b-stmt i="2">y<c>é</c></b-stmt><e/><d i="3">z</d><!--com--></doc>
EOX

sub value
{
  my $xpath = shift;
  return $xpc->findvalue ($xpath, $doc);
}

sub fails
{
  my ($xpath, $re) = @_;
  eval { &value ($xpath) };
  like ($@, $re, "$xpath fails");
}

# ends-with

is_deeply ([map { $_->nodeName () } $xpc->findnodes ('.//*[ends-with (name (),"-stmt")]', $doc)], 
           ['a-stmt', 'b-stmt'], 'ends-with in a predicate');

for my $t (['"abc","bc"', 'true'], ['"abc","ab"', 'false'], ['"abc",""', 'true'], ['"",""', 'true'],
           ['"c","abc"', 'false'], ['//c,"é"', 'true'], ['123,23', 'true'])
  {
    my ($args, $expect) = @$t;
    is (&value ("ends-with ($args)"), $expect, "ends-with ($args)");
  }

&fails ('ends-with ("a")', qr/number of arguments/);

# string-join

my $long = '-' x 5000;

for my $t (['//d/text ()'            => 'z'],
           ['//text ()'              => 'xyéz'],
           ['//text (),","'          => 'x,y,é,z'],
           ['//text (),"--"'         => 'x--y--é--z'],
           ["//text (),'$long'"      => join ($long, qw (x y é z))],
           ['/doc/*'                 => 'xyéz'],
           ['/doc/*,"--"'            => 'x--yé----z'],
           ['//e'                    => ''],
           ['//e,"--"'               => ''],
           ['//@i,"--"'              => '1--2--3'],
           ['//@xml:id,"--"'         => 'q'],
           ['//e/namespace::p,"--"'  => 'http://p'],
           ['//comment (),"--"'      => 'com'],
           ['/,"--"'                 => 'xyéz'],
           ['//none'                 => ''],
           ['//none,"--"'            => ''],
           ['//d/preceding-sibling::*/@i,","' => '1,2'],
           ['//d/@i | //a-stmt/@i,","'        => '1,3'],
           ['//@i,0'                 => '10203'])
  {
    my ($args, $expect) = @$t;
    is (&value ("string-join ($args)"), $expect, 'string-join (' . substr ($args, 0, 40) . ')');
  }

&fails ('string-join ()', qr/number of arguments/);
&fails ('string-join (//a,"b","c")', qr/number of arguments/);
&fails ('string-join ("abc")', qr/Invalid type/);
&fails ('string-join ("abc","--")', qr/Invalid type/);

is (&value ('concat ("ab","cd")'), 'abcd', 'context still works after errors');

# registerFunctions

for my $arg (undef, 1, 'abc', [], \1, $doc)
  {
    eval { &XML::LibXML::MoreFunctions::registerFunctions ($arg) };
    like ($@, qr/not an XML::LibXML::XPathContext/, 'registerFunctions rejects ' . (ref ($arg) || $arg // 'undef'));
  }

# Fortran name split over two lines, as processed by fxtran

my $split = 'XML::LibXML'->load_xml (string => << 'EOX');
<object xmlns="http://fxtran.net/#syntax"><named-E><N><n>PQL</n><cnt>&amp;</cnt>
<cnt>&amp;</cnt><n>CONV</n></N></named-E><named-E><N><n>PQLCONV</n></N></named-E><named-E><N><n>PQL</n></N></named-E></object>
EOX

is (scalar (my @n1 = $xpc->findnodes ('.//f:named-E[./f:N/f:n/text ()="PQLCONV"]', $split)), 1, 'text () misses the split name');

is (scalar (my @n2 = $xpc->findnodes ('.//f:named-E[string-join (./f:N/f:n/text ())="PQLCONV"]', $split)), 2, 'string-join finds the split name');

SKIP:
  {
    my $file = 'acpcmt.F90.xml';
    skip ("$file is not in the distribution", 1) unless (-f $file);
    my $acpcmt = 'XML::LibXML'->load_xml (location => $file);
    my @n = $xpc->findnodes ('.//f:named-E[string-join (./f:N/f:n/text ())="PQLCONV"]', $acpcmt);
    is (scalar (@n), 2, "string-join finds the split name in $file");
  }

&done_testing ();
