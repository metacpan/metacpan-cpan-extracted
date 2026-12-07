package Perl::Critic::Policy::RegularExpressions::ProhibitMultilineSpace;

use 5.010001;
use strict;
use warnings;
use Readonly;

use Perl::Critic::Utils qw/:severities/;
use base 'Perl::Critic::Policy';
use PPIx::Regexp::Lexer;
use PPIx::Regexp::Tokenizer;

our $VERSION = '0.1.5';

Readonly::Scalar my $DESC=>q{Use explicit horizontal spacing in multiline matches.};
Readonly::Scalar my $EXPL=>undef;

sub supported_parameters { return }
sub applies_to           { return qw/PPI::Token::Regexp::Match PPI::Token::Regexp::Substitute PPI::Token::QuoteLike::Regexp/ }
sub default_severity     { return $SEVERITY_HIGH }
sub default_themes       { return qw/grape bugs readability/ }

####-----------------------------------------------------------------------------

sub invalid {
	my ($self,$elem,$note)=@_;
	$note//='';
	if($note) { $note=" ($note)" }
	return $self->violation(sprintf("%s%s",$DESC,$note),$EXPL,$elem);
}

my $repeated=qr/(?:[\+\*]|{(?:\d+,?|\d*,\d+)})/;
my %nesting=map {$_=>undef} qw/PPIx::Regexp::Structure::Regexp PPIx::Regexp::Structure::Capture PPIx::Regexp::Structure::Modifier/;

sub _toPattern { my (@nodes)=@_; return join('',map {$_->content()} grep {ref($_)&&($_->isa('PPIx::Regexp::Token')||$_->isa('PPIx::Regexp::Structure::Quantifier'))} @nodes) }

# spaces=0:  At least one branch ends with \s
# spaces=1:  At least one branch ends with \s* or \s+ or \s{...}
# eol=1:     At least one branch must anchor /$/                            NOT YET FUNCTIONAL
# eol=0:     Only spaces are checked, no /$/ anchor is required             NOT YET FUNCTIONAL
sub _endsWithSpaces {
	my ($spaces,$eol,@nodes)=@_;
	#
	# Fast findings
	if(my $pattern=_toPattern(@nodes)) {
		if($spaces) {
			if( $eol&&($pattern=~/\\s$repeated\$$/))  { return 1 }
			if(!$eol&&($pattern=~/\\s$repeated\$?$/)) { return 1 }
		}
		else {
			if( $eol&&($pattern=~/\\s(?:$repeated)?\$$/))  { return 1 }
			if(!$eol&&($pattern=~/\\s(?:$repeated)?\$?$/)) { return 1 }
		}
	}
	#
	# Walk backwards and search across alternations and within groups
	my @buffer;
	foreach my $node (reverse @nodes) {
		my $r=ref($node);
		if(!$r) { next }
		#
		if(exists($nesting{$r})) {
			if(@buffer) {
				my $bpattern=_toPattern(@buffer);
				if($eol&&($bpattern=~/$repeated\$$/)) { return _endsWithSpaces(0,0,@nodes[0..$#nodes-1-$#buffer]) }
				if($eol&&($bpattern eq '$'))          { return _endsWithSpaces($spaces,0,@nodes[0..$#nodes-1-$#buffer]) }
				#
				# need to review these
				if($eol&&($#buffer==0)&&$buffer[0]->isa('PPIx::Regexp::Token')&&($buffer[0]->content() eq '$')) { return _endsWithSpaces($spaces,0,@nodes[0..$#nodes-1]) }
				if(!$eol&&!$spaces) { return } # /(...)x/ can't end with a single space, or would have been caught fast
				if(($#buffer==0)&&($buffer[0]->content()=~$repeated)) { return _endsWithSpaces(0,$eol,$node->children())||_endsWithSpaces(1,$eol,$node->children()) }
				return;
			}
			return _endsWithSpaces($spaces,$eol,$node->children());
		}
		elsif($node->isa('PPIx::Regexp::Token::Operator')&&($node->operation() eq 'alternation')) { if(_endsWithSpaces($spaces,$eol,@buffer)) { return 1 }; @buffer=() }
		elsif($node->isa('PPIx::Regexp::Token::Modifier')) { 1 }
		elsif($node->isa('PPIx::Regexp::Element')) { unshift(@buffer,$node) }
		if($eol&&($#buffer==1)) {
			if($buffer[0]->isa('PPIx::Regexp::Token')&&($buffer[0]->content() eq '$')) {
			if($buffer[1]->isa('PPIx::Regexp::Structure::Capture')||$buffer[1]->isa('PPIx::Regexp::Structure::Modifier')) {
				return _endsWithSpaces($spaces,0,@nodes[0..$#nodes-1]);
			} }
		}
	}
	if(@buffer) {
		if($#buffer==$#nodes)                { return }
		if(_endsWithSpaces($spaces,$eol,@buffer)) { return 1 }
	}
	return;
}

sub violates {
	my ($self,$elem,$document)=@_;
	if(my $regexp=$document->ppix_regexp_from_element($elem)) { $regexp->modifier_asserted('m') || return }
	else { return }
	my $lexer=PPIx::Regexp::Lexer->new(PPIx::Regexp::Tokenizer->new($elem));
	$lexer || return;
	if(_endsWithSpaces(1,1,grep {$_&&$_->isa('PPIx::Regexp::Structure::Regexp')} $lexer->lex())) { return $self->invalid($elem) }
	return;
}

####-----------------------------------------------------------------------------

1;

__END__

=pod

=head1 NAME

Perl::Critic::Policy::RegularExpressions::ProhibitMultilineSpace - The whitespace class matches unexpected newlines in multiline mode

=head1 DESCRIPTION

Regular expressions frequently leverage C<\s> but in multi-line mode the behavior may produce surprising results.  Explicit use of C<\h>, C<\n>, and C<\r>, is recommended to avoid ambiguity.

  $x=~s/^\s*|\s*$//mg;         # no
  $x=~s/^\h*|\h*$//mg;         # yes
  $x=~s/^ *| *$//mg;           # yes
  $x=~s/^[ \t]*|[ \t]*$//mg;   # yes
  $x=~s/^[\h\n]*|[\h\n]*$//mg; # yes, explicit if intentional

This policy will be violated by any occurence of a whitespace class (\s) followed by any arbitrary-count quantifier (including numeric ranges) that is anchored to the end of the line.  Patterns such as C<(foo|\s*$)> are violations.  Despite C<\s{0,1}> not causing violations to the examples below, any C<{m,n}> is matched as a violating quantifier.

=head2 Examples

To remove spaces from the beginning and end of lines, it's common to write C<s/^\s*|\s*$//mg>.  For example, with the following input (spaces shown as periods):

  .one.
  two
  .
  three

the output removes the blank line entirely:

  one
  two
  three(newline removed)

However, if the input is

  .one.
  two
  (empty line)
  three

the output becomes

  one
  twothree(newline removed)

Using C<s/^\h*|\h*$//mg> instead gives the expected four lines trimmed.

If the goal is to remove blank lines, and the trailing newline, do so explicitly with C<s/\n+/\n/sg>, or specify the newline for replacement with C<s/^\h*|[\h\n]*$//mg>.

As a second example, consider replacing linewise tag/macro content in file, with C<$tag> like C<{{{\s*name\s*}}}>.  A replacement could be a while loop, but a simple case would be C<s/^\s*$tag\s*$/stuff/mg>.  For an input of

  {{{ name }}}
  (blank line)
  {{{name}}}
  (blank line)

The output would be

  stuffstuff(no terminal newline)

whereas using C<\h> gives the expected result.

=head1 NOTES

Hiding the space in a character class is not a violation.

=head1 BUGS

Probably.  Look-around assertions are not well tested.

=head1 SEE ALSO

L<perlre>

L<RegularExpressions::ProhibitEnumeratedClasses|Perl::Critic::Policy::RegularExpressions::ProhibitEnumeratedClasses>

L<RegularExpressions::RequireDotMatchAnything|Perl::Critic::Policy::RegularExpressions::RequireDotMatchAnything>

L<RegularExpressions::RequireLineBoundaryMatching|Perl::Critic::Policy::RegularExpressions::RequireLineBoundaryMatching>

=cut
