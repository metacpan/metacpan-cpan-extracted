#!/usr/bin/perl
use strict;
use warnings;
use Getopt::Long;
use Pod::Usage;
use Pod::Literate;
sub tangle {
	my ($fn,%opt)=@_;
	my $parser=Pod::Literate->new(noindex=>!$opt{indexing},listtargets=>$opt{listtargets});
	$parser->parse_from_file($fn);
}

my %opt=(
	help   =>undef,
	verbose=>undef,
	files  =>[],
	'indexing'=>1,
	'listtargets'=>0, # just list the targets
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
	'index!' =>\$opt{indexing},
	'targets'=>\$opt{listtargets},
);
if($opt{help}) { pod2usage(-verbose=>2,-exitval=>2) }

foreach my $fn (@{$opt{files}}) { tangle($fn,%opt) }
__END__
=pod

=head1 NAME

podtangle.pl - Tangle a Pod::Literate document to its targets

=head1 SYNOPSIS

  podtangle.pl [--help] [--no-index] [--targets] <file...>

  options:
    --index:    generate the index file (default true)
    --targets:  list the files that would be generated

=cut


