#!/usr/bin/perl
use strict;
use warnings;
use Getopt::Long;
use Pod::Usage;
use Pod::Literate;
my ($title,%seen);
my (%index);

sub indexNames {
	my ($ifn)=@_;
	if(!%index) {
	if((-r $ifn)&&open(my $fh,'<',"$ifn.idx")) {
		local($/);
		my $idx=<$fh>;
		close($fh);
		eval $idx;
		if($@) { die($@) }
	} }
	return Pod::Literate::indexDeclarationList(%index);
}

sub indexUsage {
	my ($ifn)=@_;
	if(!%index) {
	if((-r $ifn)&&open(my $fh,'<',"$ifn.idx")) {
		local($/);
		my $idx=<$fh>;
		close($fh);
		eval $idx;
		if($@) { die($@) }
	} }
	return Pod::Literate::indexUsageList(%index);
}

sub weave {
	my ($fn,$nested)=@_;
	if($seen{$fn}) { die "Circular dependency:  $fn" }
	$seen{$fn}=1;
	open(my $fh,'<',$fn) or die "open:  $!";
	my $ignore;
	while(<$fh>) {
		while(/\bC<\s*D<([^>]+)>/) {
			my $name=$1; $name=~s/^\s*//; $name=~s/\s*$//;
			s/\bC<\s*D<[^>]+>\s*(=\s*)?/C<E<lt> $name E<gt>=/;
		}
		if(0) { 1 }
		elsif($ignore&&/^\s*$/) { $ignore=0 }
		elsif($ignore)          { 1 }
		elsif(/^=for +literate:command section (\w+)/) {
			my $cmd=$1;
			if   ($cmd eq 'names') { print indexNames($fn) }
			elsif($cmd eq 'usage') { print indexUsage($fn) }
		}
		elsif(/^=for\h+literate:command\h+include\h*=/) { $ignore=1 }
		elsif(/^=for\h+literate:command\h+import\h*=\h*(.*)$/) {
			my $ifn=$1;
			weave($ifn,1);
			delete($seen{$ifn});
		}
		elsif($nested&&/^=(?:pod|cut)/) { $ignore=1 }
		elsif(/^=for +literate:command +target=/)  { $ignore=1 }
		elsif(/^=for +literate +target:/)          { $ignore=1 } # deprecated
		elsif(/^=end\h+literate/)                   { undef($title); $ignore=1 }
		elsif(/^=for\h+literate\h+\.\h*$/)          { undef($title); $ignore=1 }
		elsif(/^=begin\h+literate\h+\+?(\H.*?)\h*$/) { $title=$1; $ignore=1 }
		elsif(/^=for\h+literate\h+\+?(\H.*?)\h*$/)   { $title=$1; $ignore=1 }
		elsif($title&&/^(\h*)\S/) { print "$1< $title >=\n$_"; undef($title) }
		else { print }
	}
	close($fh);
}

my %opt=(
	help   =>undef,
	verbose=>undef,
	files  =>[],
);
sub forFile {
	my ($fn)=@_;
	if(!-e $fn) { die "File does not exist:  $fn" }
	if(!-r $fn) { die "File is not readable:  $fn" }
	push @{$opt{files}},$fn;
}

GetOptions(
	'h|help'   =>\$opt{help},
	'v|verbose'=>\$opt{verbose},
	'files=s'  =>\@{$opt{files}},
	'<>'       =>\&forFile,
);
if($opt{help}) { pod2usage(-verbose=>2,-exitval=>2) }

foreach my $fn (@{$opt{files}}) { weave($fn) }
__END__
=pod

=head1 NAME

podweave.pl - Weave a Pod::Literate document into plain POD

=head1 SYNOPSIS

  podweave.pl [--help] <file...>

=cut


