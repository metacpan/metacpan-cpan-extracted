#!/usr/bin/perl

use strict;
use warnings;
use File::Temp qw/tempfile/;
use Pod::Literate;
use Test::More tests=>7;

sub randword { my ($L)=@_; $L//=6; return join('',map {chr(int(97+rand(26)))} (1..$L)) }

subtest 'target set/get'=>sub {
	plan tests=>1;
	my $literate=Pod::Literate->new();
	my $name=randword();
	$literate->targetSet($name);
	is($literate->target(),$name,'round trip');
};

subtest 'section set/get'=>sub {
	plan tests=>1;
	my $literate=Pod::Literate->new();
	my ($name,$text)=(randword(),randword(64));
	$literate->sectionAppend($name,$text);
	is($literate->section($name),$text,'round trip');
};

subtest 'section reference matching'=>sub {
	plan tests=>2;
	my ($re);
	my $doc="one #< ONE ># one\ntwo #<TWO># two\n";
	$re=Pod::Literate::sectionRegexp('ONE'); $doc=~s/$re/AAA/g;
	is($doc,"one AAA one\ntwo #<TWO># two\n",'Replacement one');
	$re=Pod::Literate::sectionRegexp('TWO'); $doc=~s/$re/BBB/g;
	is($doc,"one AAA one\ntwo BBB two\n",'Replacement two');
};

subtest 'section references in code'=>sub {
	plan tests=>1;
	my $code=join("\n",
		q|#< bol >#|,
		q|  #< spaces >#|,
		q|#< dual A >##<dualB>#|,
		q|if(#< conditionA >#) { #<actionA># }|,
	);
	my %expect=map {$_=>1} ('bol','spaces','dual A','dualB','conditionA','actionA');
	my %seen=map {$_=>1} Pod::Literate::codeSectionNames($code);
	is_deeply(\%seen,\%expect,'All matched names');
};

subtest 'indentation'=>sub {
	plan tests=>5;
	my $uf=\&Pod::Literate::unindent;
	my $if=\&Pod::Literate::indent;
	#
	is(&$uf("space\n  one\n    two\n"),  "space\n  one\n    two\n",'Unindent:  Zero spaces');
	is(&$uf("  space\n  one\n    two\n"),"space\none\n  two\n",    'Unindent:  Two spaces');
	is(&$uf("\tspace\n\tone\n\t\ttwo\n"),"space\none\n\ttwo\n",    'Unindent:  One tab');
	#
	is(&$if("one\ntwo\nfoo\n",'  '),      "  one\n  two\n  foo\n",      'Indent:  Two spaces');
	is(&$if("one\n  two\n    foo\n","\t"),"\tone\n\t  two\n\t    foo\n",'Indent:  Tab');
};

subtest 'Tangling'=>sub {
	plan tests=>9;
	my ($tfha,$tfna)=tempfile(undef,UNLINK => 1); # target A
	my ($tfhb,$tfnb)=tempfile(undef,UNLINK => 1); # target B
	my ($tfhs,$tfns)=tempfile(undef,UNLINK => 1); # source file
	my ($tfht,$tfnt)=tempfile(undef,UNLINK => 1); # imported source
	my ($tfhu,$tfnu)=tempfile(undef,UNLINK => 1); # included source
	close($tfha); close($tfhb);
	my $import=qq|
=for literate Say something in2resting

	print "Hello world!\\n";

=for literate .
|;
	my $include=qq|
=head1 Some Constants

It is obvious that C<D<FIFTY PERCENT>=0.5> is one half.
|;
	my $doc=qq|
=pod

=for literate:command target=$tfna

=head1 First target

Some text.

=begin literate Header

	#!/usr/bin/perl
	use strict; use warnings;

=end literate

=for literate:command import=$tfnt

=begin literate $tfna

	#< Header >#
	#< Inline conditional >#
	#< Say something in2resting >#
	# test blank lines begin
	#< Test Blank Lines begin >#
	# test blank lines for
	#< Test Blank Lines for >#
	# test blank lines end

=end literate

The conditional will check inline behavior.

=for literate Inline conditional

	if(#< Fifty percent chance >#) { print "Greetings!\\n" }

=for literate .

This will be true fifty percent of the time.  (See Constants include file).

=for literate:command include=$tfnu

=for literate Fifty percent chance

	rand()>#< FIFTY PERCENT >#

=for literate .

=head2 Testing blank line behavior

The goal here is to show that begin/for has slightly different behavior with terminal newline handling.

=begin literate Test Blank Lines begin

	# first

=end literate

=begin literate Test Blank Lines begin

	# second

=end literate

=for literate Test Blank Lines for

	# first

=for literate .

=for literate Test Blank Lines for

	# second

=for literate .

=head1 Second target

=for literate:command target=$tfnb

Here is some text.

The print statement is constructed of two components.  With C<D< leading word >Second> and C<D<+tailing word> = output>, the full statement can be constructed in the main script:

=for literate $tfnb

	#!/usr/bin/perl
	use strict; use warnings;
	print "#<leading word>##< tailing word  >#!\\n";
	#< Say something in2resting >#

=for literate .

=cut
|;
	print $tfhs $doc;     close($tfhs);
	print $tfht $import;  close($tfht);
	print $tfhu $include; close($tfhu);
	#
	my $literate=Pod::Literate->new();
	$literate->parse_from_file($tfns);
	#
	my $result;
	{ open(my $fh,'<',$tfna); local($/); $result=<$fh>; close($fh); }
	is($result,
q|#!/usr/bin/perl
use strict; use warnings;

if(rand()>0.5) { print "Greetings!\n" }
print "Hello world!\n";
# test blank lines begin
# first

# second

# test blank lines for
# first
# second
# test blank lines end

|,'Generated script');
	#
	{ open(my $fh,'<',$tfnb); local($/); $result=<$fh>; close($fh); }
	is($result,
q|#!/usr/bin/perl
use strict; use warnings;
print "Second output!\n";
print "Hello world!\n";
|,'Generated second script');
	#
	#
	my %index;
	{ open(my $fh,'<',"$tfns.idx"); local($/); my $t=<$fh>; close($fh); eval($t) };
	ok($index{reference}{'Fifty percent chance'}{'Inline conditional'},'Generated index:  reference');
	is($index{declaration}{'Inline conditional'}[0]{loc}[0],'First target (6)','Generated index:  declaration');
	unlink("$tfns.idx");
	my $indexNameList=Pod::Literate::indexDeclarationList(%index);
	my $indexCallList=Pod::Literate::indexUsageList(%index);
	like($indexNameList,qr/^=item\h*"Fifty percent chance".*L<.*First target.*>/m,'Index weave, name, head1');
	like($indexNameList,qr/^=item\h*"Test Blank Lines begin".*L<.*Testing blank line behavior.*>/m,'Index weave, name, head2');
	like($indexNameList,qr/^=item\h*"Say something in2resting".*no heading/m,'Index weave, name, import, no header');
	like($indexCallList,qr/^=item\h*"Inline conditional".*\Q$tfna\E/m,'Index weave, usage, file');
	like($indexCallList,qr/^=item\h*"Fifty percent chance".*Inline conditional/m,'Index weave, usage, nested');
};

subtest 'invalid declarations'=>sub {
	plan tests=>2;
	my $doc=qq|=begin :literate Section\n\n  Code\n\n=end :literate\n|;
	my $literate=Pod::Literate->new();
	eval { $literate->parse_string_document($doc) };
	like($@,qr/not .*supported/,'=begin :literate');
	#
	$doc=qq|=for :literate Section\n\n  Code\n\n=for :literate .\n|;
	eval { $literate->parse_string_document($doc) };
	like($@,qr/not .*supported/,'=for :literate');
};

