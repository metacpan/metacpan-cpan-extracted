package Markdown::Render;

use strict;
use warnings;

use Carp;
use Data::Dumper;
use English qw(-no_match_vars);
use HTML::Entities::Lite qw(decode_entities);
use HTTP::Tiny;
use IO::Scalar;
use JSON;
use List::Util qw(none);

our $VERSION = '2.1.2';

use parent qw(Class::Accessor::Fast);

__PACKAGE__->follow_best_practice;

__PACKAGE__->mk_accessors(
  qw(
    body
    css
    engine
    git_email
    git_user
    html
    infile
    markdown
    mode
    no_title
    raw
    render
    title
  )
);

use Readonly;

Readonly::Scalar our $GITHUB_API  => 'https://api.github.com/markdown';
Readonly::Scalar our $EMPTY       => q{};
Readonly::Scalar our $SPACE       => q{ };
Readonly::Scalar our $TOC_TITLE   => 'Table of Contents';
Readonly::Scalar our $TOC_BACK    => 'Back to Table of Contents';
Readonly::Scalar our $DEFAULT_CSS => 'https://cdn.simplecss.org/simple-v1.css';
Readonly::Scalar our $TRUE        => 1;
Readonly::Scalar our $FALSE       => 0;

caller or __PACKAGE__->main;

########################################################################
sub new {
########################################################################
  my ( $class, @args ) = @_;

  my %options = ref $args[0] ? %{ $args[0] } : @args;

  $options{title}  //= $TOC_TITLE;
  $options{css}    //= $options{nocss} ? $EMPTY : $DEFAULT_CSS;
  $options{mode}   //= 'markdown';
  $options{engine} //= 'github';

  my $self = $class->SUPER::new( \%options );

  if ( $self->get_infile ) {
    open my $fh, '<', $self->get_infile
      or die 'could not open ' . $self->get_infile;

    local $RS = undef;

    $self->set_markdown(<$fh>);

    close $fh;
  }

  return $self;
}

########################################################################
sub normalize_anchor {
########################################################################
  my ( $class, $heading ) = @_;

  my $anchor = lc decode_entities($heading);

  $anchor =~ s/\A\s+|\s+\z//gxsm;
  $anchor =~ s/[^\w\s-]//gxsm;
  $anchor =~ s/\s/-/gxsm;

  return $anchor;
}

########################################################################
sub pod_to_markdown {
########################################################################
  my ( $class, $source ) = @_;

  if ( !eval { require Pod::Markdown; 1 } ) {
    croak "POD conversion requires Pod::Markdown: $EVAL_ERROR";
  }

  my $markdown = $EMPTY;
  my $fh       = IO::Scalar->new( \$markdown );

  my $parser = Pod::Markdown->new(
    markdown_fragment_format => sub {
      my ( $parser, $fragment ) = @_;

      return $class->normalize_anchor($fragment);
    },
  );

  $parser->output_fh($fh);
  $parser->parse_file($source);

  close $fh;

  return $markdown;
}

########################################################################
sub toc_back {
########################################################################
  my ($self) = @_;

  return $self->normalize_anchor( $self->get_title );
}

########################################################################
sub back_to_toc {
########################################################################
  my ( $self, $message ) = @_;

  $message ||= $TOC_BACK;

  $message =~ s/[(]\"?(.*?)\"?[)]/$1/xsm;

  return sprintf '[%s](#%s)', $message, $self->toc_back;
}

########################################################################
sub _code_fence {
########################################################################
  my ( $line, $fence ) = @_;

  if ( defined $fence ) {
    my $delimiter = substr $fence, 0, 1;
    my $length    = length $fence;

    return
      if $line =~ /\A[ ]{0,3}\Q$delimiter\E{$length,}[ \t]*\r?\n?\z/xsm;

    return $fence;
  }

  if ( $line =~ /\A[ ]{0,3}(`{3,}|~{3,})([^\r\n]*)/xsm ) {
    my ( $opening, $info ) = ( $1, $2 );

    return
      if substr( $opening, 0, 1 ) eq q{`} && $info =~ /`/xsm;

    return $opening;
  }

  return;
}

########################################################################
sub finalize_markdown {
########################################################################
  my ($self) = @_;

  my $markdown = $self->get_markdown;

  die "no markdown yet\n"
    if !$markdown;

  my $fh = IO::Scalar->new( \$markdown );

  my $final_markdown;
  my $fence;

  while ( my $line = <$fh> ) {

    my $previous_fence = $fence;
    $fence = _code_fence( $line, $fence );

    if ( defined $previous_fence || defined $fence ) {
      $final_markdown .= $line;
      next;
    }

    $line =~ s/^\!\#/\#/xsm;  # ! used to prevent including header in TOC

    if ( $line =~ /^\@TOC\@/xsm ) {
      my $toc = $self->create_toc;

      chomp $toc;

      $line =~ s/\@TOC\@/$toc/xsm;
    }

    my $title = $self->get_title;

    if ( $line =~ /\@TOC_TITLE\@/xsm ) {
      $line =~ s/\@TOC_TITLE\@/$title/xsm;
    }

    my $git_user  = $self->get_git_user  // 'anonymouse';
    my $git_email = $self->get_git_email // 'anonymouse@example.com';

    if ( $line =~ /\@GIT_(USER|EMAIL)\@/xsm ) {
      $line =~ s/\@GIT_USER\@/$git_user/xsm;

      $line =~ s/\@GIT_EMAIL\@/$git_email/xsm;
    }

    my $date;

    while ( $line =~ /\@DATE[(]?(.*?)[)]?\@/xsm ) {
      my $format = $1 ? $1 : '%Y-%m-%d';

      $date = $self->format_date($format);

      $line =~ s /\@DATE[(]?(.*?)[)]?\@/$date/xsm;
    }

    if ( $line =~ /\@TOC_BACK[(]?(.*?)[)]?\@/xsm ) {
      my $back = $self->back_to_toc($1);

      $line =~ s/\@TOC_BACK[(]?(.*?)[)]?\@/$back/xsm;
    }

    $final_markdown .= $line;
  }

  close $fh;

  $self->set_markdown($final_markdown);

  return $self;

}

########################################################################
sub _render_with_text_markdown {
########################################################################
  my ($self) = @_;

  eval { require Text::Markdown::Discount; };

  if ($EVAL_ERROR) {
    carp "no Text::Markdown::Discount available...using GitHub API.\n$EVAL_ERROR";
    return $self->_render_with_github;
  }

  my $markdown = $self->get_markdown;
  my $html     = Text::Markdown::Discount::markdown($markdown);

  if ( $self->get_raw ) {
    $self->set_html($html);
  }
  else {
    $self->fix_anchors($html);
  }

  return $self;
}

########################################################################
sub fix_anchors {
########################################################################
  my ( $self, $html_raw ) = @_;

  my $fh = IO::Scalar->new( \$html_raw );

  my $html;

  while ( my $line = <$fh> ) {
    # Unwrap the GitHub permalink markup before generating our anchor.
    $line =~ s{
      \A([ \t]*)<div[ ]class="markdown-heading">[ \t]*
      (<h[1-6]\b[^>]*>.*?</h[1-6]>)[ \t]*
      <a\b[^>]*>.*?</a>[ \t]*</div>([ \t]*\r?\n?)\z
    }{$1$2$3}xsm;

    $html .= _fix_header($line);
  }

  close $fh;

  $self->set_html($html);

  return $self;
}

########################################################################
sub _fix_header {
########################################################################
  my ($line) = @_;

  if ( $line =~ m{\A([ \t]*)<h([1-6])((?:[ \t][^>]*)?)>(.*?)</h\2>([ \t]*\r?\n?)\z}xsm ) {
    my ( $indent, $hn, $attributes, $header, $ending ) = ( $1, $2, $3, $4, $5 );

    # Explicit heading IDs belong to the author or rendering engine.
    return $line if $attributes =~ /\s id \s* =/xsm;

    my $text = $header;
    $text =~ s/<[^>]*>//gxsm;

    my $anchor = __PACKAGE__->normalize_anchor($text);

    return $line if !length $anchor;

    $line = sprintf qq{%s<a id="%s" class="anchor" href="#%s"></a><h%s%s>%s</h%s>%s},
      $indent, $anchor, $anchor, $hn, $attributes, $header, $hn, $ending;
  }

  return $line;
}

########################################################################
sub render_markdown {
########################################################################
  my ($self) = @_;

  if ( $self->get_engine eq 'github' ) {
    return $self->_render_with_github;
  }
  elsif ( $self->get_engine eq 'text_markdown' ) {
    return $self->_render_with_text_markdown;
  }
  else {
    croak 'invalid engine: ' . $self->get_engine;
  }
}

########################################################################
sub _render_with_github {
########################################################################
  my ($self) = @_;

  my $markdown = $self->get_markdown;

  my $mode = $self->get_mode;

  if ( none { $mode eq $_ } qw(gfm markdown) ) {
    $mode = 'markdown';
  }

  my $ua = HTTP::Tiny->new;

  my $rsp = $ua->post(
    $GITHUB_API,
    { content => to_json( { text => $markdown, mode => $mode } ),
      headers => { 'Content-Type' => 'application/json' },
    }
  );

  croak 'could not render using GitHub API: ' . $rsp->{status} . ' ' . $rsp->{reason}
    if !$rsp->{success};

  if ( $self->get_raw ) {
    $self->set_html( $rsp->{content} );
    return $self;
  }

  $self->fix_github_html( $rsp->{content} );

  return $self->fix_anchors( $self->get_html );
}

########################################################################
sub fix_github_html {
########################################################################
  my ( $self, $html_raw ) = @_;

  # Only rewrite local fragment links and IDs, not external URLs.
  $html_raw =~ s{(<[a-zA-Z](?:[^>"']|"[^"]*"|'[^']*')*>)}{_fix_github_tag($1)}gxsme;

  $self->set_html($html_raw);

  return $self;
}

########################################################################
sub _fix_github_tag {
########################################################################
  my ($tag) = @_;

  $tag =~ s{(\s+(?:id|href)\s*=\s*)(["'])(.*?)\2|("[^"]*"|'[^']*')}{
    if ( defined $4 ) {
      $4;
    }
    else {
      my ( $attribute, $quote, $value ) = ( $1, $2, $3 );
      if ( $attribute =~ /\A\s+id/xsm ) {
        $value =~ s/\Auser-content-//xsm;
      }
      elsif ( $value =~ /\A\#/xsm ) {
        $value =~ s/\A\#user-content-/\#/xsm;
        $value =~ s/%60//gxsm;
      }
      sprintf '%s%s%s%s', $attribute, $quote, $value, $quote;
    }
  }gxsme;

  return $tag;
}

########################################################################
sub format_date {
########################################################################
  my ( $self, $template ) = @_;

  require Date::Format;

  $template =~ s/[(]\"?(.*?)\"?[)]/$1/xsm;

  my $val = eval { Date::Format::time2str( $template, time ); };

  return $EVAL_ERROR ? '<undef>' : $val;
}

########################################################################
sub create_toc {
########################################################################
  my ($self) = @_;

  my $markdown = $self->get_markdown;

  my $fh = IO::Scalar->new( \$markdown );

  my $toc = $self->get_no_title ? $EMPTY : "# \@TOC_TITLE\@\n\n";

  my $fence;

  while ( my $line = <$fh> ) {
    my $previous_fence = $fence;
    $fence = _code_fence( $line, $fence );

    next if defined $previous_fence || defined $fence;

    chomp $line;

    $line =~ /^(\#+)\s+(.*?)$/xsm && do {
      my $level = $1;

      my $indent = $SPACE x ( 2 * ( length($level) - 1 ) );

      my $topic = $2;

      my $link = $self->normalize_anchor($topic);

      $toc .= sprintf "%s* [%s](#%s)\n", $indent, $topic, $link;
    };
  }

  close $fh;

  return $toc;
}

########################################################################
sub print_html {
########################################################################
  my ( $self, %options ) = @_;

  my $fh = $options{fh} // *STDOUT;

  if ( !$options{body} ) {
    print {$fh} $self->get_html;

    return;
  }

  my $css   = exists $options{css}   ? $options{css}   : $self->get_css;
  my $title = exists $options{title} ? $options{title} : $self->get_infile;

  my $title_section = $title ? "<title>$title</title>" : $EMPTY;

  my $css_section
    = $css
    ? qq{<link href="$css" rel="stylesheet" type="text/css" />}
    : $EMPTY;

  my @head = grep { $_ ? $_ : () } ( $title_section, $css_section );

  my $head_section = q{};

  if (@head) {
    unshift @head, '<head>';
    push @head, '</head>';

    $head_section = join "\n", @head;
  }

  my $body = $self->get_html;

  print {$fh} <<"END_OF_TEXT";
<html>
  $head_section
  <body>
    $body
  </body>
</html>
END_OF_TEXT

  return;
}

########################################################################
sub main {
########################################################################

  my $md = Markdown::Render->new(
    infile => shift @ARGV,
    css    => $DEFAULT_CSS
  );

  $md->finalize_markdown->render_markdown;

  $md->print_html;

  exit 0;
}

1;

## no critic (RequirePodSections)

__END__

=pod

=head1 NAME

Markdown::Render - Process Markdown, convert POD, and render HTML

=head1 SYNOPSIS

 use Markdown::Render;

 my $md = Markdown::Render->new( infile => 'README.md.in' );

 $md->finalize_markdown;
 print $md->get_markdown;

 # Render the processed Markdown as a complete HTML document.
 $md->render_markdown->print_html( body => 1 );

 # Convert POD to Markdown.
 my $markdown = Markdown::Render->pod_to_markdown('module.pod');

From the command line:

 markdown-render README.md.in > README.md
 markdown-render --render README.md > README.html
 markdown-render --both README.md.in > README.html
 markdown-render --pod lib/My/Module.pm > README.md

=head1 DESCRIPTION

Markdown::Render is a documentation processing utility. It provides
three independent operations:

=over 4

=item * Process Markdown directives to generate a table of contents,
back links, dates and Git author metadata.

=item * Convert POD to Markdown with internal link fragments compatible
with the heading normalization used by this module.

=item * Render Markdown as HTML using GitHub's Markdown API or
L<Text::Markdown::Discount>.

=back

These operations can be combined or used independently. Processing
Markdown directives does not require access to GitHub or an HTML
rendering engine.

POD conversion requires the optional L<Pod::Markdown> module.
Local HTML rendering requires the optional L<Text::Markdown::Discount>
module. If the latter cannot be loaded, rendering falls back to the
GitHub API. GitHub rendering sends the Markdown to an external service.

For a version of Text::Markdown::Discount with code fence support, see
L<https://github.com/rlauer6/text-markdown-discount>.

=head1 MARKDOWN DIRECTIVES

Directives are expanded by C<finalize_markdown>. The original
Markdown is replaced by the processed Markdown.

=over 4

=item * C<@TOC@>

Insert a table of contents generated from hash-prefixed headings.
Place this directive at the beginning of its own line. Prefix a
heading with C<!#> instead of C<#> to omit it from the table of contents.
The exclamation mark is removed during processing.

=item * C<@TOC_TITLE@>

Insert the configured table of contents title.

=item * C<@TOC_BACK@>

Insert a link back to the table of contents. Supply custom link text
with C<@TOC_BACK(Back to Index)@>. If the TOC title is suppressed,
provide a corresponding heading yourself if you need back links.

=item * C<@DATE@>, C<@DATE(format)@>

Insert the current date using L<Date::Format> format strings.
The default format is C<%Y-%m-%d>.

=item * C<rlauer6>, C<rclauer@gmail.com>

Insert the configured Git username and email address. The command-line
utility reads these values from repository-local and global Git
configuration files. Programmatic callers may supply them directly.

=back

Directives and headings inside recognized backtick- or tilde-fenced
code blocks are left untouched. The processor is not a complete
Markdown parser; indented code blocks and fences nested within lists
or block quotes are not separately recognized.

=head1 METHODS AND SUBROUTINES

=head2 new

 new( options )

Accepts a hash or hash reference of options. Accessor-backed options
can also be set or retrieved using C<set_NAME> and C<get_NAME> methods.

=over 5

=item css

URL of a CSS file to add to head section of printed HTML.

=item engine

One of C<github> or C<text_markdown>.

default: github

=item git_user

Name of the git user that is used in the C<GIT_USER> tag.

=item git_email

Email address of the git user that is used in the C<GIT_EMAIL> tag.

=item infile

Path to a Markdown file. When supplied, the constructor reads the file
into the Markdown attribute.

=item markdown

Text of the markdown to be rendered.

=item mode

If using the GitHub API, mode can be either C<gfm> or C<markdown>.

default: markdown

=item no_title

Boolean that indicates that no title should be added to the table of
contents.

default: false

=item title

Title to be used for the table of contents. The default is
C<Table of Contents>.

=item raw

Return the HTML engine output without anchor postprocessing.

=item nocss

Suppress the default CSS URL when no explicit CSS value is supplied.
This is a constructor option, not an accessor.

=back

=head2 normalize_anchor

  my $anchor = Markdown::Render->normalize_anchor('What Belongs in project.mk');

Returns a lowercase fragment identifier without the leading hash.
HTML entities are decoded, punctuation other than underscores and
hyphens is removed, and whitespace is converted to hyphens.
The method accepts heading text, not arbitrary HTML or Markdown markup.
It does not disambiguate duplicate headings.

=head2 pod_to_markdown

  my $markdown = Markdown::Render->pod_to_markdown('module.pod');

Converts POD from a filename or an open filehandle to Markdown and
returns the resulting text. Internal link fragments use the same
normalization as C<create_toc> and the generated HTML anchors.

L<Pod::Markdown> is an optional dependency and is loaded only when
this method is invoked. An exception is thrown if it is unavailable.
The method does not interpolate Markdown::Render directives or render
HTML; use C<finalize_markdown> and C<render_markdown> as appropriate.

As with Markdown headings, duplicate heading names are not
independently disambiguated by this method. Links to POD list items
may not have corresponding anchors in Markdown.

=head2 create_toc

Returns the generated table of contents as Markdown without changing
the stored Markdown. The title, when enabled, is represented by the
C<@TOC_TITLE@> directive until interpolation.

=head2 back_to_toc

 my $link = $md->back_to_toc('Back to Index');

Returns a Markdown link to the normalized table of contents title.
The default link text is C<Back to Table of Contents>.

=head2 toc_back

Returns the normalized table of contents title without a leading hash.

=head2 finalize_markdown

Updates the markdown by interpolating the custom keywords. Invoking this
method will create a table of contents and replace keywords with their
values.

Invoke this method before C<render_markdown> when directive expansion
is desired. Rendering alone does not expand directives.

Returns the L<Markdown::Render> object.

=head2 render_markdown

Renders the current Markdown using the configured engine. Retrieve the
result using C<get_html>, or output it using C<print_html>. Unless raw
mode is enabled, the HTML is postprocessed to provide heading anchors
and, for GitHub, adjust local fragment references.

Returns the L<Markdown::Render> object.

=head2 print_html

 print_html( body => 1, fh => $fh )

Writes the rendered HTML to the supplied filehandle, or STDOUT.
Without a true C<body> option, only the HTML fragment is printed.

=over 5

=item css

URL of a CSS style sheet to include in the head section. If omitted,
uses the renderer CSS attribute. An explicit undefined or empty value
suppresses the stylesheet link.

=item title

Title to be added in the head section of the document. If omitted,
uses the renderer input filename. An explicit undefined or empty value
suppresses the title element.

=item body

If true, wrap the rendered fragment in an HTML document.

=item fh

Output filehandle. Defaults to STDOUT.

=back

=head1 AUTHOR

Rob Lauer - rlauer6@comcast.net

=head1 LICENSE

This software is licensed under the same terms as Perl.

=head1 SEE ALSO

L<GitHub Markdown API|https://docs.github.com/en/rest/markdown>
L<Text::Markdown::Discount>

=cut
