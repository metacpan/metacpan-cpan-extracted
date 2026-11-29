#!/usr/bin/perl
use strict;
use warnings;
my ($title);
my (%index);

sub indexNames {
	my ($ifn)=@_;
	my @res;
	if(!%index) {
	if((-r $ifn)&&open(my $fh,'<',"$ifn.idx")) {
		local($/);
		my $idx=<$fh>;
		close($fh);
		eval $idx;
		if($@) { die($@) }
	} }
	foreach my $name (sort {$a cmp $b} keys(%{$index{declaration}//{}})) {
		my (@decls,%seen);
		foreach my $decl (@{$index{declaration}{$name}}) {
			my $tgt=$$decl{loc}[-1]; $tgt=~s/ \(\d+\)$//;
			my $short=sprintf('%s %s',join('.',@{$$decl{idx}}),join(' ',@{$$decl{loc}})); $short=~s/\//E<sol>/g;
			my $reference=sprintf('L<%s|/"%s">',$short,$tgt);
			if(!$seen{$reference}) { push @decls,$reference; $seen{$reference}=1 }
		}
		push @res,sprintf('=item "%s":  %s',$name,join('; ',@decls));
	}
	if(!@res) { return '' }
	return sprintf("\n=over\n\n%s\n\n=back\n\n",join("\n\n",@res));
}

sub indexUsage {
	my ($ifn)=@_;
	my @res;
	if(!%index) {
	if((-r $ifn)&&open(my $fh,'<',"$ifn.idx")) {
		local($/);
		my $idx=<$fh>;
		close($fh);
		eval $idx;
		if($@) { die($@) }
	} }
	foreach my $name (sort {$a cmp $b} keys(%{$index{reference}//{}})) {
		my @callers=sort {$a cmp $b} keys(%{$index{reference}{$name}});
		push @res,sprintf('=item "%s":  %s',$name,join('; ',@callers));
	}
	if(!@res) { return '' }
	return sprintf("\n=over\n\n%s\n\n=back\n\n",join("\n\n",@res));
}

while(<>) {
	while(/\bC<\s*D<([^>]+)>/) {
		my $name=$1; $name=~s/^\s*//; $name=~s/\s*$//;
		s/\bC<\s*D<[^>]+>\s*(=\s*)?/C<E<lt> $name E<gt>=/;
	}
	if(0) { 1 }
	elsif(/^=for +literate:command section (\w+)/) {
		my $cmd=$1;
		if   ($cmd eq 'names') { print indexNames($ARGV) }
		elsif($cmd eq 'usage') { print indexUsage($ARGV) }
	}
	elsif(/^=for +literate:command +target=/)  { 1 }
	elsif(/^=for +literate +target:/)          { 1 } # deprecated
	elsif(/^=end\h+literate/)                   { undef($title) }
	elsif(/^=for\h+literate\h+\.\h*$/)          { undef($title) }
	elsif(/^=begin\h+literate\h+\+?(\H.*?)\h*$/) { $title=$1 }
	elsif(/^=for\h+literate\h+\+?(\H.*?)\h*$/)   { $title=$1 }
	elsif($title&&/^(\h*)\S/) { print "$1< $title >=\n$_"; undef($title) }
	else { print }
}

