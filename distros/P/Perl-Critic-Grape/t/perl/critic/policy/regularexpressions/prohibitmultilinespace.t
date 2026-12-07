#!/usr/bin/perl

use strict;
use warnings;
use Perl::Critic;
use Perl::Critic::Policy::RegularExpressions::ProhibitMultilineSpace;

use PPIx::Regexp::Lexer;
use PPIx::Regexp::Tokenizer;

use Test::More tests=>5;

my $failure=qr/explicit.*spacing/;

if(0) {
	my @entries=('one','two','','three');
	my $expect=join("\n",@entries)."\n";
	my @programs=(
		q{$txt=~s/^ *| *$//mg},
		q{$txt=~s/^[ \t]*|[ \t]*$//mg},
		q{$txt=~s/^\h*//mg;$txt=~s/\h*$//mg},
		q{$txt=~s/^\h*|\h*$//mg},
		q{$txt=~s/^\h*|\h*$//mg;$txt=~s/\n+/\n/sg},
		q{$txt=~s/^[\h\n]*|[\h\n]*$//mg},
		q{$txt=~s/^\h*|[\h\n]*$//mg},
		q{$txt=~s/^\s*//mg;$txt=~s/\s*$//mg},
		q{$txt=~s/^\s*|\s*$//mg},
		q{$txt=~s/^\s*|\s*?$//mg},
		q{$txt=~s/^\s*|(?=\s).$//mg},
		q{$txt=~s/^\s*|\s*$//mg;$txt=~s/$/\n/s},
		q{$txt=~s/\n\s*|\s*\n/\n/sg;$txt=~s/^\s*//s},
		q{$txt=~s/^\s*(.*?)\s*$/$1/mg},
		q{$txt=~s/^\s*([^\n]*?)\s*$/$1/mg},
		q{$txt=join("\n",map {s/^\s*|\s*$//gr} split(/\n/,$txt))},
	);
	my $finishidx=1+$#entries;
	foreach my $program (@programs) {
		my %failure;
		my @prespace=map {0} (0..$finishidx);
		while($prespace[$finishidx]<1) {
			my @postspace=map {0} (0..$finishidx);
			while($postspace[$finishidx]<1) {
				my @rows=
					map {$$_[1]."\n"}
					map {[$$_[0],sprintf('%s%s',$postspace[$$_[0]]?' ':'',$$_[1])]}
					map {[$$_[0],sprintf('%s%s',$prespace[$$_[0]]?' ':'',$$_[1])]}
					map {[$_,$entries[$_]]}
					(0..$#entries);
				my $txt=join('',@rows);
				my $pretxt=$txt; $pretxt=~s/\n/\\n/sg;
				eval $program;
				if($@) { print STDERR "error:  $@\n" }
				elsif($txt ne $expect) { $txt=~s/\n/\\n/sg; $failure{$txt}//=$pretxt }
				my $i=0; $postspace[0]++;
				while(($i<$finishidx)&&($postspace[$i]>1)) { $postspace[$i]=0; $i++; $postspace[$i]++ }
			} # postspace
			my $i=0; $prespace[0]++;
			while(($i<$finishidx)&&($prespace[$i]>1)) { $prespace[$i]=0; $i++; $prespace[$i]++ }
		} # prespace
		if(%failure) {
			print STDERR "\nErrors for program $program:\n";
			while(my ($k,$v)=each %failure) {
				print STDERR "  got '$k', example from '$v'\n";
			}
		}
		else { print STDERR "\nProgram worked for $program\n" }
	} # programs
	print "\n\n";
	...;
}

subtest 'Ends with spaces and anchor, basic'=>sub {
	plan tests=>240;
	my @repeated=('*','+','{2}','{0,}','{,2}','{0,2}');
	my $f=\&Perl::Critic::Policy::RegularExpressions::ProhibitMultilineSpace::_endsWithSpaces;
	foreach my $repeat (@repeated) {
	foreach my $code (
		q{\s%s$},
		q{(\s*)%s$},
		q{(\s*$)%s$},
		q{(\s)%s$},
		q{(\s%s)*$},
		q{(\s%s)$},
		q{(\s%s$)},
		q{(\s%s$)*$},
		q{(?:\s*$)%s$},
		q{(?:\s)%s$},
		q{(?:\s%s)*$},
		q{(?:\s%s)$},
		q{(?:\s%s$)},
		q{(?:\s%s$)*$},
		#
		q{hi|\s%s$},
		q{\s%s$|hi},
		q{(hi|\s%s)$},
		q{(hi|\s%s$)},
		q{(\s%s|hi)$},
		q{(\s%s$|hi)},
		q{(?:hi|\s%s)$},
		q{(?:hi|\s%s$)},
		q{(?:\s%s|hi)$},
		q{(?:\s%s$|hi)},
		#
		q{hi|bye|\s%s$},
		q{hi|\s%s$|bye},
		q{\s%s$|hi|bye},
		q{(hi|bye|\s%s)$},
		q{(hi|bye|\s%s$)},
		q{(hi|\s%s|bye)$},
		q{(hi|\s%s$|bye)},
		q{(\s%s|hi|bye)$},
		q{(\s%s$|hi|bye)},
		q{(?:hi|bye|\s%s)$},
		q{(?:hi|bye|\s%s$)},
		q{(?:hi|bye|\s%s$)$},
		q{(?:hi|\s%s|bye)$},
		q{(?:hi|\s%s$|bye)},
		q{(?:\s%s|hi|bye)$},
		q{(?:\s%s$|hi|bye)},
	) {
		my $regexp=sprintf($code,$repeat);
		ok(&$f(1,1,PPIx::Regexp::Lexer->new(PPIx::Regexp::Tokenizer->new("/$regexp/"))->lex()),$regexp);
	} }
};

subtest 'Does not end with spaces and anchor, basic'=>sub {
	plan tests=>30;
	my $f=\&Perl::Critic::Policy::RegularExpressions::ProhibitMultilineSpace::_endsWithSpaces;
	foreach my $code (
		q{\s*},
		q{\s$},
		q{(\s*)},
		q{(\s)$},
		q{(\s*)},
		q{(\s$)},
		q{(?:\s*)},
		q{(?:\s)$},
		q{(?:\s*)},
		q{(?:\s$)},
		#
		q{hi|\s*},
		q{hi|\s$},
		q{\s*|hi},
		q{\s$|hi},
		q{(hi|\s*)},
		q{(hi|\s)$},
		q{(hi|\s*)},
		q{(hi|\s$)},
		q{(\s*|hi)},
		q{(\s|hi)$},
		q{(\s*|hi)},
		q{(\s$|hi)},
		q{(?:hi|\s*)},
		q{(?:hi|\s)$},
		q{(?:hi|\s*)},
		q{(?:hi|\s$)},
		q{(?:\s*|hi)},
		q{(?:\s|hi)$},
		q{(?:\s*|hi)},
		q{(?:\s$|hi)},
	) {
		ok(!&$f(1,1,PPIx::Regexp::Lexer->new(PPIx::Regexp::Tokenizer->new("/$code/"))->lex()),$code);
	}
};

my (@extraSpacesAnchored,@extraSpacesNoanchor,@extraSpaceAnchored);
if($ENV{TESTEXTRA}) {
	my $maxl=23;
	my @notS=(qw/hi bye/);
	my @repeated=('*','+','{2}','{0,}','{,2}','{0,2}');
	my %hasSS=map {("\\s$_"=>1)} @repeated; # has spaces
	foreach my $px (keys %hasSS) {
	foreach my $py (keys(%hasSS),@notS) {
		foreach my $pz (
			# "$px\$",
			"($px)",
			"(?:$px)",
			"$px|$py",
			"$py|$px",
			"$py$px",
		) { $hasSS{$pz}=1 }
		foreach my $V (@repeated) { foreach my $pz ("($px)$V","(?:$px)$V") { $hasSS{$pz}=1 } }
	} foreach my $x (grep {length($_)>$maxl} keys(%hasSS)) { delete($hasSS{$x}) } }
	foreach my $x (grep {length($_)>$maxl} keys(%hasSS)) { delete($hasSS{$x}) }
	#
	my %hasSA=map {("\\s$_\$"=>1)} @repeated; # has spaces+anchor
	foreach my $px (keys %hasSS) {
		foreach my $pz ("($px)\$","(?:$px)\$") { $hasSA{$pz}=1 }
	}
	foreach my $x (grep {length($_)>$maxl} keys(%hasSA)) { delete($hasSA{$x}) }
	#
	my %hasOA=map {$_=>1} ('\s','\s$'); # has one space, possibly anchored
	foreach (1..2) {
		my %more;
		foreach my $px (keys %hasOA) {
		foreach my $py (keys(%hasOA),@notS) {
			foreach my $pz (
				"($px)",
				"(?:$px)",
				"$px|$py",
				"$py|$px",
				"$py$px",
				"$px\$",
				"($px)\$",
				"(?:$px)\$",
				"($px|$py)\$",
				"($py|$px)\$",
				"($py$px)\$",
			) { $more{$pz}=1 }
		} foreach my $x (grep {length($_)>$maxl} keys(%more)) { delete($more{$x}) } }
		foreach my $k (keys %more) { $hasOA{$k}=1 }
	}
	#
	push @extraSpacesAnchored,keys(%hasSA);
	push @extraSpacesNoanchor,keys(%hasSS);
	push @extraSpaceAnchored,keys(%hasOA);
}

subtest 'Ends with spaces and anchor, generated'=>sub {
	plan tests=>5+$#extraSpacesAnchored+$#extraSpacesNoanchor+$#extraSpaceAnchored;
	my $f=\&Perl::Critic::Policy::RegularExpressions::ProhibitMultilineSpace::_endsWithSpaces;
	foreach my $code (q{\s*$},@extraSpacesAnchored) {
		ok(&$f(1,1,PPIx::Regexp::Lexer->new(PPIx::Regexp::Tokenizer->new("/$code/"))->lex()),$code);
	}
	foreach my $code (q{\s*},@extraSpacesNoanchor,@extraSpaceAnchored) {
		ok(!&$f(1,1,PPIx::Regexp::Lexer->new(PPIx::Regexp::Tokenizer->new("/$code/"))->lex()),"$code (no)");
	}
};

subtest 'Invalid cases'=>sub {
	plan tests=>12+$#extraSpacesAnchored;
	my $critic=Perl::Critic->new(-profile=>'NONE',-only=>1,-severity=>1);
	$critic->add_policy(-policy=>'Perl::Critic::Policy::RegularExpressions::ProhibitMultilineSpace',-params=>{});
	foreach my $code (
		q{$x=~s/\s*$//m},
		q{$x=~s/^\s*|\s*$//m},
		q{$x=~s/(hi|\s*)$//m},
		#
		q{$x=~/(\s*$)/m},
		q{$x=~/(\s*)$/m},
		q{$x=~/(hi|\s*$)/m},
		q{$x=~/(hi|\s*)$/m},
		q{$x=~/(?:\s*$)/m},
		q{$x=~/(?:\s*)$/m},
		q{$x=~/(?:hi|\s*$)/m},
		q{$x=~/(?:hi|\s*)$/m},
		(map {sprintf('$x=~s/%s//m',$_)} @extraSpacesAnchored),
	) {
		like(($critic->critique(\$code))[0],$failure,$code);
	}
};

subtest 'Valid cases'=>sub {
	plan tests=>16+$#extraSpacesNoanchor+$#extraSpaceAnchored;
	my $critic=Perl::Critic->new(-profile=>'NONE',-only=>1,-severity=>1);
	$critic->add_policy(-policy=>'Perl::Critic::Policy::RegularExpressions::ProhibitMultilineSpace',-params=>{});
	foreach my $code (
		q{$x=~s/\h*$//m},
		q{$x=~s/^\h*|\h*$//m},
		q{$x=~s/(hi|\h*)$//m},
		#
		q{$x=~/(\h*$)/m},
		q{$x=~/(\h*)$/m},
		q{$x=~/(hi|\h*$)/m},
		q{$x=~/(hi|\h*)$/m},
		q{$x=~/(?:\h*$)/m},
		q{$x=~/(?:\h*)$/m},
		q{$x=~/(?:hi|\h*$)/m},
		q{$x=~/(?:hi|\h*)$/m},
		#
		q{$x=~s/[\s]*$//m},
		q{$x=~/(?m:hi|\s*$)/},
		#
		q{$x=~s/^\s*|(?=\s).$//mg},
		#
		(map {sprintf('$x=~s/%s//m',$_)} @extraSpacesNoanchor),
		(map {sprintf('$x=~s/%s//m',$_)} @extraSpaceAnchored),
	) {
		is_deeply([$critic->critique(\$code)],[],$code);
	}
};
