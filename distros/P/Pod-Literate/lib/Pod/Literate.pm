package Pod::Literate;
use parent 'Pod::Simple';
our $VERSION='0.0.9';
use strict;
use warnings;
use Data::Dumper; # index dump
use File::Basename qw/dirname/;
use File::Path qw/make_path/;

my $cache='--PODLITERATECACHE--';
my $tagL='#<';
my $tagR='>#';
my $reSection=qr/$tagL\h*(.+?)\h*$tagR/;

sub new {
	my ($class,%opt)=@_;
	my $self=$class->SUPER::new();
	if(exists($$self{$cache})) { die 'Basic Pod::Simple object unexpectedly contains the Pod::Literate cache key' }
	$$self{$cache}={
		ofn      =>[],    # the output filenames for the tangled application
		section  =>{},    # the collection of named sections
		mode     =>'',    # scanning mode, to distinguish begin/for tags
		target   =>undef, # defined and destroyed while scanning
		collector=>undef, # defined and destroyed while scanning
		#
		buildidx =>!($opt{noindex}//0), # set by tangle
		idxidx   =>[],    # tracks the current heading count in the pod
		idxloc   =>[],    # tracks the current section in the pod
		index    =>{},    # holds all locations that define or use named sections
		#
		parents  =>{map {$_=>1} @{$opt{parents}//[]}}, # Anything listed here will not be imported again
		listTargets => $opt{listtargets},
		buildTargets=>!$opt{nobuildtargets}&&!$opt{listtargets},
		dep      =>{},    # used during tangling to compute dependencies
	};
	$self->accept_targets('literate','literate:command');
	$self->expand_verbatim_tabs(0);
	$self->accept_codes('D');
	return $self;
}

sub targetSet {
	my ($self,$name)=@_;
	$$self{$cache}{target}=$name;
	$self->storeIndex($name);
	return $self;
}

sub target {
	my ($self)=@_;
	return $$self{$cache}{target};
}

sub sectionAppend {
	my ($self,$section,$text)=@_;
	$$self{$cache}{section}{$section}.=$text;
	foreach my $name (codeSectionNames($text)) { $$self{$cache}{index}{reference}{$name}{$section}=1 }
}

sub section {
	my ($self,$section)=@_;
	return $$self{$cache}{section}{$section};
}

sub sectionRegexp {
	my ($name)=@_;
	return qr/$tagL\h*\Q$name\E\h*$tagR/;
}

sub initCollection {
	my ($self,$text)=@_;
	$$self{$cache}{collector}=$text//'';
	return $self;
}

sub collected {
	my ($self)=@_;
	return unindent($$self{$cache}{collector});
}

sub clearCollection {
	my ($self)=@_;
	delete(@{$$self{$cache}}{qw/target collector/});
	return $self;
}

sub unindent {
	my ($s)=@_;
	if($s=~/^(\h+)/) {
		my $indent=$1;
		$s=~s/^\Q$indent\E//mg;
	}
	return $s;
}

sub indent {
	my ($code,$indent)=@_;
	if(!$indent) { return $code }
	$code=~s/^/$indent/emg;
	return $code;
}

sub trackLocation {
	my ($self,$element,$line,$header)=@_;
	if($element&&($element=~/^head(\d)/)) {
		my $n=-1+$1;
		splice(@{$$self{$cache}{idxidx}},1+$n);
		splice(@{$$self{$cache}{idxloc}},1+$n);
		$$self{$cache}{idxidx}[$n]++;
		$$self{$cache}{idxloc}[$n]=$line//0;
	}
	elsif($header) {
		$header=~s/\n$//;
		if(my $fn=$self->importing()) { $$self{$cache}{idxloc}[-1]=sprintf('%s (%s %d)',$header,$fn,$$self{$cache}{idxloc}[-1]) }
		else { $$self{$cache}{idxloc}[-1]=sprintf('%s (%d)',$header,$$self{$cache}{idxloc}[-1]) }
	}
}

sub storeIndex {
	my ($self,$section)=@_;
	if(!$$self{$cache}{buildidx}) { return }
	push @{$$self{$cache}{index}{declaration}{$section}},{ idx=>[@{$$self{$cache}{idxidx}}],loc=>[@{$$self{$cache}{idxloc}}] };
}

sub indexDeclarationList {
	my (%index)=@_;
	my @res;
	foreach my $name (sort {$a cmp $b} keys(%{$index{declaration}//{}})) {
		my (@decls,%seen);
		foreach my $decl (@{$index{declaration}{$name}}) {
			my $reference='(no heading)';
			if(my $tgt=$$decl{loc}[-1]) {
				$tgt=~s/ \([^()]*\d+\)$//;
				my $short=sprintf('%s %s',join('.',@{$$decl{idx}}),join(' ',@{$$decl{loc}})); $short=~s/\//E<sol>/g;
				$reference=sprintf('L<%s|/"%s">',$short,$tgt);
			}
			if(!$seen{$reference}) { push @decls,$reference; $seen{$reference}=1 }
		}
		push @res,sprintf('=item "%s":  %s',$name,join('; ',@decls));
	}
	if(!@res) { return "\n(No entries)\n\n" }
	return sprintf("\n=over\n\n%s\n\n=back\n\n",join("\n\n",@res));
}

sub indexUsageList {
	my (%index)=@_;
	my @res;
	foreach my $name (sort {$a cmp $b} keys(%{$index{reference}//{}})) {
		my @callers=sort {$a cmp $b} keys(%{$index{reference}{$name}});
		push @res,sprintf('=item "%s":  %s',$name,join('; ',@callers));
	}
	if(!@res) { return "\n(No entries)\n\n" }
	return sprintf("\n=over\n\n%s\n\n=back\n\n",join("\n\n",@res));
}

sub mergeIndex {
	my ($self,$index)=@_;
	my $dst=$$self{$cache}{index};
	while(my ($name,$sections)=each %{$$index{reference}//{}}) {
	foreach my $section (keys %$sections) {
		$$dst{reference}{$name}{$section}=1 } }
	while(my ($k,$v)=each %{$$index{declaration}//{}}) {
		push @{$$dst{declaration}{$k}},@$v }
	return $self;
}

sub importing {
	my ($self)=@_;
	if(%{$$self{$cache}{parents}}) {
		if(my $fn=$self->source_filename()) { $fn=~s/.*[\/\\]//; return $fn }
		return 1;
	}
	return;
}

sub _handle_element_start {
	my ($self,$element,$attribute)=@_;
	my $target=$$attribute{target}//'';
	if($target eq ':literate') { die 'Non-data paragraphs are not currently supported via ":literate"' }
	if($element eq 'D') {
		$$self{$cache}{mode}='declare';
		$self->clearCollection()->initCollection();
		return;
	}
	if($element=~/^head/) {
		if($$self{$cache}{buildidx}) {
			$self->trackLocation($element,$$attribute{start_line});
			$$self{$cache}{mode}='head';
			$self->clearCollection();
			$self->initCollection();
		}
		return;
	}
	if($element eq 'Document') {
		return;
	}
	if($target!~/^literate(?::command)?$/) { return }
	if(my $name=$self->target()) {
		$self->sectionAppend($name, $self->collected());
		$self->clearCollection()->initCollection();
		return;
	}
	if($element eq 'for') {
		if($target eq 'literate:command') { $$self{$cache}{mode}='command' }
		else { $$self{$cache}{mode}=$$attribute{'~really'} }
		if($$attribute{title}) { my $s=$$attribute{title}; $s=~s/^\+//; $self->targetSet($s) }
		$self->initCollection();
	}
}

sub _handle_element_end {
	my ($self,$element,$attribute)=@_;
	if($element eq 'for') {
		my ($mode,$collected)=@{$$self{$cache}}{qw/mode collector/};
		if(($mode eq 'command')&&($collected=~/^target=(.+)$/)) {
			push @{$$self{$cache}{ofn}},$1;
			$self->clearCollection();
		}
		elsif(($mode eq '=for')&&($collected=~/^target:(.+)$/)) {
			print STDERR "=for literate target: is deprecated; use =for literate:command\n";
			push @{$$self{$cache}{ofn}},$1;
			$self->clearCollection();
		}
		elsif(($mode eq 'command')&&($collected=~/^(import|include)=(.+)$/)) {
			my ($type,$filename)=($1,$2);
			if(!-r $filename) { print STDERR "Import unreadable for $filename\n" }
			elsif($$self{$cache}{parents}{$filename}) {
				my $ourname=$self->source_filename()//'stdin';
				print STDERR "Circular import when requesting $filename from $ourname\n";
			}
			else {
				my $child=$self->new(
					noindex       =>!$$self{$cache}{buildidx},
					listtargets   =>$$self{$cache}{listTargets},
					nobuildtargets=>($type eq 'include'),
					parents       =>[grep {$_} $self->source_filename(),keys(%{$$self{$cache}{parents}})]);
				$child->parse_from_file($filename);
				$self->mergeIndex($$child{$cache}{index});
				#
				# Do this as two passes to accurately detect naming conflicts
				foreach my $k (grep {defined($$self{$cache}{section}{$_})} keys %{$$child{$cache}{section}}) {
					print STDERR "Import $filename appends to parent section $k\n" }
				while(my ($k,$v)=each %{$$child{$cache}{section}}) { $self->sectionAppend($k,$v) }
			}
			$self->clearCollection();
		}
		elsif(($mode eq 'command')&&($collected=~/^section (names|usage)/)) { 1 }
		elsif(($mode eq '=for')&&($collected eq ".\n")) {
			$self->clearCollection();
		}
		elsif($mode eq '=for') {
			my $s=$collected; $s=~s/^\+//; $s=~s/\n$//s;
			$self->targetSet($s);
			$self->initCollection();
		}
		elsif($self->target()) {
			$self->sectionAppend($self->target(), $self->collected());
			$self->clearCollection();
		}
		$$self{$cache}{mode}='';
	}
	elsif(($element eq 'D')&&('declare' eq $$self{$cache}{mode})) {
		my $s=$$self{$cache}{collector}; $s=~s/^\s*\+?//; $s=~s/\s*\n*$//;
		$self->targetSet($s);
		$self->initCollection();
	}
	elsif(($element eq 'C')&&('declare' eq $$self{$cache}{mode})) {
		my $collected=$self->collected();
		$collected=~s/^\s*=//;
		$self->sectionAppend($self->target(),$collected);
		$self->clearCollection();
		$$self{$cache}{mode}='';
	}
	elsif(($element=~/^head/)&&$$self{$cache}{mode} eq 'head') {
		$self->trackLocation(undef,undef,$self->collected());
		$$self{$cache}{mode}='';
		$self->clearCollection();
	}
	elsif($element eq 'Document') {
		$self->tangle();
	}
}

sub _handle_text {
	my ($self,$text)=@_;
	if(defined($$self{$cache}{collector})) { $$self{$cache}{collector}.=$text."\n" }
}

sub tangle {
	my ($self)=@_;
	my (%tobuild,@todo); # prebuild to keep the loops separate
	$self->prepareSections();
	while(my ($ka,$refb)=each %{$$self{$cache}{dep}}) { $tobuild{$ka}={map {$_=>1} keys(%$refb)} }
	while(my @names=sort grep {!%{$tobuild{$_}}} keys(%tobuild)) {
		push @todo,@names;
		delete(@tobuild{@names});
		foreach my $name (values %tobuild) { delete(@$name{@names}) }
	}
	foreach my $name (@todo) { $self->tangleSection($name) }
	foreach my $ofn (@{$$self{$cache}{ofn}}) {
	if(my $oft=$self->section($ofn)) {
		if($$self{$cache}{buildTargets}) {
			make_path(dirname($ofn));
			open(my $fh,'>',$ofn) or die "write $ofn:  $!";
			print $fh $oft;
			close($fh);
		}
		elsif($$self{$cache}{listTargets}) { print "$ofn\n" }
	} }
	if(!$self->importing()&&$$self{$cache}{buildidx}&&(my $ifn=$self->source_filename())) {
		if($$self{$cache}{buildTargets}) {
			open(my $fh,'>',"$ifn.idx") or die "write $ifn.idx:  $!";
			print $fh Data::Dumper->new([$$self{$cache}{index}],['*index'])->Indent(0)->Purity(0)->Dump();
			close($fh);
		}
		elsif($$self{$cache}{listTargets}) { print "$ifn.idx\n" }
	}
	return $self;
}

sub tangleSection {
	my ($self,$name)=@_;
	my $section=$$self{$cache}{section}{$name};
	foreach my $import (keys %{$$self{$cache}{dep}{$name}}) {
		my $re=sectionRegexp($import);
		my $code=$$self{$cache}{section}{$import}; $code=~s/\n$//s;
		while($section=~/^(\h*)$re\h*$/m) {
			my $icode=indent($code,$1);
			$section=~s/^\h*$re\h*$/$icode/em;
		}
		$section=~s/$re/$code/ge;
	}
	$$self{$cache}{section}{$name}=$section;
}

sub codeSectionNames {
	my ($code)=@_;
	my %names;
	while($code=~m/$reSection/g) { $names{$1}=1 }
	return keys(%names);
}

sub prepareSections {
	my ($self)=@_;
	my ($changed,$sections,%dep,%missing,%cyclic)=(1);
	$sections=$$self{$cache}{section};
	while(my ($k,$code)=each %$sections) {
		foreach my $name (codeSectionNames($code)) {
			if(!defined($$sections{$name})) { $missing{$name}=1 }
			$dep{$k}{$name}=1;
		}
	}
	if(%missing) { die 'Name referenced but not defined:  '.join(q{; },sort keys %missing) }
	while($changed) { $changed=0;
		foreach my $ka (keys %dep) {
		foreach my $kb (keys %{$dep{$ka}}) {
			foreach my $kc (keys %{$dep{$kb}}) {
				my $d=$dep{$ka}{$kb}+$dep{$kb}{$kc};
				if(!defined($dep{$ka}{$kc})||($dep{$ka}{$kc}<$d)) {
					$dep{$ka}{$kc}=$d; $changed=1;
					if($ka eq $kc) { $cyclic{$ka}=1 }
				} }
		} }
	}
	if(%cyclic) { die 'Sections contain cyclic dependencies:  '.join(q{, },sort keys %cyclic) }
	$$self{$cache}{dep}=\%dep;
	return $self;
}

1;

__END__

=pod

=head1 NAME

Pod::Literate - Literate programming through POD, for general applications or specifications managed by AI/Copilot/Claude/ChatGPT

=head1 VERSION

Version 0.0.9

=head1 SYNOPSIS

  podweave.pl  Module.pod | pod2text
  podtangle.pl Module.pod
  perl -e 'use Module; ...'

  # Within POD
  ---------------------------------------
  =for literate:command target=filename
  ---------------------------------------
  =begin literate filename

    code

  =end literate
  ---------------------------------------
  =begin literate Name

    code

  =end literate
  ---------------------------------------
  =for literate Name

    code

  =for literate .
  ---------------------------------------
  Inline C<D<name>=some code> declaration
  ---------------------------------------
  #< Reference a name >#
  ---------------------------------------
  =for literate:command section names
  ---------------------------------------
  =for literate:command section usage
  ---------------------------------------

=head1 DESCRIPTION

Literate programming naturally structures code based on its written specification.  Traditionally this permitted organization of very large applications in languages that initially focused on single-file development, which slowly extended to multiple files used as basic imports.  With the advance of projects spanning many directories and isolation into objects, and the propensity to author code with minimal comments and documentation, literate programming became an historical curiosity.

With AI/LLM tools focused on software development assistance, it is possible to leverage literate programming to build specifications for applications and interfaces.  Given the natural-language focus of this approach, LLMs benefit from and can better maintain consistency with specifications.  Code again becomes focused on small, isolated, well-tested goals that can be merged together to form larger systems.

These specifications can be processed in two ways.  A I<tangle> command permits coalescing all named sections into the final application.  A I<weave> operation generates the specification with all relevant visible elements.  In C<Pod::Literate>, the weave application is L<perlpod> itself and its associated formatters (L<pod2man> etc.).

=head2 Backwards Incompatibility

I<IMPORTANT>:  This is an early version.  Monitor the version change logs for additional information about forthcoming functional changes.

=over

=item Section declaration versus addition

Expect the behavior of C<literate Name> and C<literate +Name> to change in the future.  Specifically, it is likely that the additive form will be required for all concatenated sections in the future, as a mechanism to clearly state "This section may be extended".

=item Unused sections

Unused sections may become failures, warnings, etc.

=item Weave behavior

Weave is currently a lightweight mechanism to fix up the source POD with a small number of tricks.  There may be circumstances where a full POD rescan becomes necessary.  Currently indexing, for example, is handled through the Unix trick of creating index files, but for obvious reasons this may not be ideal in the long term.

=back

=head1 FORMAT FEATURES

The module, C<Pod::Literate>, is implemented using the formatting features of L<perlpod>.  At this time, either C<=begin> or C<=for> may be used to declare I<named sections> of code.  They have different end-of-line behaviors.  Both declarations are visible when using the I<weave> command, but C<perlpod> will hide the C<=begin> sections if C<weave> is not used first.

=head2 begin and end

The begin and end command paragraphs are used to create named sections of code, and must appear in pairs:

	=begin literate Descriptive name

	...

	=end literate

When processing the start of these blocks, a title attribute is set with the "Descriptive name" which is used to identify the target section into which the text contents will be stored.  The C<begin/end> is best suited for code blocks, such as complete subroutines or functions, because the final blank line before the C<=end> I<will> be included in the code.  These sections will be hidden with plain C<perlpod>, but are visible when using C<weave>.

Notice, I<at this time>, that the classic additive syntax for a named section is supported, in particular

	=begin literate +Descriptive name

	...

	=end literate

but this is equivalent to the non-additive name.  In particular, if sections appear more than once, the contents are always concatenated.  (This is subject to change, additional warnings, etcetera).

=head2 for

The C<=for> command paragraph may also be used to create named sections of code, and must appear paired with and ending C<for> statement:


	=for literate Descriptive name

	...

	=for literate .

The stand-alone period is mandatory to signal the end of content collection.  The target section is still identified by the "Descriptive name".  The C<for/for> is best suited for referenced lines of code, one or multiple lines, because the final blank line before the ending C<=for> I<will not> be included in the code.  These sections will be visible with plain C<perlpod>, and are visible when using C<weave>.

The additive syntax also works for sections created with C<=for>.

=head2 Inline declarations

An inline definition is formatted code within a paragraph containing a declared name, indicated with the 'D' formatting code.  It has the following form:

	C<D<name>=some code>

The equal sign is not required, but any sequence of leading spaces and a I<single> equal sign will be removed from the defined code.  That is:

	C<D<name> code> becomes "code"
	C<D<name> = 5>  becomes " 5"
	C<D<name>===5>  becomes "==5"

=head2 Section names

Sections named in C<=begin> and C<=for> tags are limited only by L<perlpod> functionality.  Each name is I<referenced> in code by placing it within commented identifiers as:

	#< Descriptive name >#

Leading and trailing spaces are ignored, but otherwise only the sequence C<E<gt>#> would be illegal in a name.

=head2 Vertical Spacing

The behavior of single and concatenated begin and for blocks differs with regards to blank lines.  Blank lines appear

  when               after each reference    between concatenations
  using begin/end    yes                     yes
  using for/for      no                      no

Consider this example:

  =begin literate subs

    sub AAA {
      #< for lines >#
    }

  =end literate

  =begin literate subs

    sub BBB {
      #< for lines >#
    }

  =end literate

  =for literate for lines

    # comment 1

  =for literate .

  =for literate for lines

    # comment 2

  =for literate .

The result of C<tangle> will be:

  sub AAA {
    # comment 1
    # comment 2
  }
    (blank line here)
  sub BBB {
    # comment 1
    # comment 2
  }
    (blank line here)

For greater control, defined C<#E<lt> blank E<gt>#> and place it as needed.

=head2 Horizontal Spacing

References are included verbatim where they appear, so begin/end blocks are typically not appropriate in the middle of lines.  Consider

  =begin literate example

    if(#< begin inline >#) { #< for inline ># }

  =end literate

  =begin literate begin inline

    begin line

  =end literate

  =for literate for inline

    for line

  =for literate .

The result of C<tangle> will be:

  if(begin line
  ) { for line }

Note that C<#E<lt> for inline E<gt>##E<lt> for inline E<gt>#> will yield two references I<without> an inside newline, but multiple, concatenated declarations of C<=for literate> will still have a blank line between each.

This permits declarations such as

  =for literate header

    =head

  =for literate .

to be used in cases such as C<#E<lt>headerE<gt>#1  Title>.

=head1 COMMANDS

=head2 Output

An output filename should be specified via

  =for literate:command target=Module.pm

Multiple targets may be specified by repeating the command, once for each output file.  Each target C<filename> must have a defined section C<=begin literate filename> or C<=for literate filename>.  Relative and full path specifications are permitted.

Note that the weave command still produces single-file output and does not split documentation into multiple files.

The old syntax will be deprecated:  C<=for literate target:Module.pm>

=head2 Indexes

By default, C<podtangle> generates an index file matching the source filename suffixed with the extension ".idx".  The index contains all declared code section names, the sub/sections in the document where the declarations were made, and the calling section.

The index of section name declarations may be obtained by including the following in the POD:

  =for literate:command section names

A cross reference of section names and callers may be obtained with

  =for literate:command section usage

The linking limitations of POD apply.  It's recommended that headings/items be unique to avoid linking ambiguity.

Line numbers in index entries are the location in I<the source file>, since different POD formatters will produce different line numbers in the output.

=head2 Imports

Basic functionality for imported POD is available as

	=for literate:command import=filename

Files may be imported multiple times, but import cycles are not permitted.  At this time, imports that append to existing sections emit a warning.

Index entries from imports are rendered as the imported filename and the location in I<the imported file>.  Note that document links may misbehave if files are imported multiple times.

=head3 Includes

To include the named section definitions from a file, but not import its POD contents use

	=for literate:command include=filename

=head1 TODO

The following are being considered.  No particular priority order here.

=over

=item done Support C<=for literate:command import=filename>

Done with 0.0.7.

=item done Support C<=for literate:command include=filename>

Done with 0.0.8.

=item todo Table of contents

Some POD renderings generate their own tables of contents.  Others do not, notably github.

=item todo Output file selection

Something like C<tangle --include=regexp --exclude=regexp> to select which output files should be generated.

=item todo No make directories

Provide C<tangle --no-mkdir> to skip writing files that would require making a directory chain.

=item todo Cross reference formatting

Formatting and content control for the cross references.

=item todo Tangle cleaning mode

Not straightforward due to subdirectory creation, and can be handled with C<tangle --targets> and suitable tools, but a direct C<--clean> option would be the traditional "distclean" Makefile target.  Philosophy here would be "it's easier to remove everything and restore the repository copy", but this could be misinterpreted and dangerous.  Lower priority unless some better use cases and guardrails can be defined.  EG "remove all directory chains if they are empty, but not otherwise".

=item todo Detect/reject invalid sequences like begin/for, begin/begin, for title/for title

Unknown status.  POD itself can identify some of these.

=item todo Blank code lines

Blank lines after subroutines have improved with updates to C<=begin>, but there are still cases where it may be worthwhile to support additional filtering instructions during tangling, or when sections are loaded.

This may be entirely the responsibility of a later style tool, but it should be possible to get actual blank lines without having to put those blank lines around the reference.  Maybe some C<#nl> or equivalent, which would still look nicer than some lengthy C<# blank line #> type of comment.

Another approach would be, since this is Perl POD, to permit enabling spaces around balanced blocks that are denoted, such as C<sub>.

=item todo Tests

Generally tests will appear in different sections, but it's possible to write a specification where the tests are associated with each section.  Unfortunately, for concatenated sections the tests might be more difficult to arrange prior to tangling.

=item todo Reference wildcards

Support C<#E<lt> Name.* E<gt>#> to select all matching names, alphabetical order

=item todo Tangle and Weave options

Weave should automatically insert headers, eg "Generated by..." or "Edit the original at...".

Tangle warnings versus error conditions.

Tangle/Weave automatic insertion of "(this code has not yet been defined)".

=back

=head1 SEE ALSO

* L<perlpod>

* L<Pod::Simple>

* L<Wikipedia|https://en.wikipedia.org/wiki/Literate_programming>

* L<Literate Programming FAQ|https://ctan.math.utah.edu/ctan/tex-archive/help/comp.programming.literate_FAQ>

=cut
