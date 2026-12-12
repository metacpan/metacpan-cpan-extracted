package Markdown::Render::CLI;

use strict;
use warnings;

use Carp;
use Cwd;
use Config::Tiny;
use CLI::Simple::Constants qw(:chars :booleans);
use CLI::Simple::Utils qw(choose);
use English qw(-no_match_vars);
use File::Basename;

use Markdown::Render;

our $VERSION = '2.1.2';

use parent qw(CLI::Simple);

caller or exit __PACKAGE__->main();

########################################################################
sub cmd_version {
########################################################################
  my ($self) = @_;

  my ($name) = File::Basename::fileparse( $PROGRAM_NAME, qr/[.][^.]+$/xsm );

  print {*STDOUT} "$name $VERSION\n";

  return $SUCCESS;
}

########################################################################
sub get_git_user {
########################################################################
  my ($self) = @_;

  my ( $git_user, $git_email );

  my @files = ( getcwd . '/.git/config' );

  if ( defined $ENV{HOME} ) {
    push @files, "$ENV{HOME}/.gitconfig";
  }

  for (@files) {
    next if !-e $_;

    my $config = eval { Config::Tiny->read($_); };

    next if !$config || !$config->{user};

    $git_user  //= $config->{user}{name};
    $git_email //= $config->{user}{email};

    last if $git_user && $git_email;
  }

  return ( $git_user, $git_email );
}

########################################################################
sub new {
########################################################################
  my ( $class, @args ) = @_;

  # spoof CLI::Simple - force command render and preserve argument position
  unshift @ARGV, 'render';

  return $class->SUPER::new(@args);
}

########################################################################
sub init {
########################################################################
  my ($self) = @_;

  if ( $self->get_raw ) {
    $self->set_body($FALSE);
  }

  return;
}

########################################################################
sub cmd_render {
########################################################################
  my ($self) = @_;

  my $markdown;

  require IO::Interactive;

  my $infile = $self->get_infile;

  if ( !$infile ) {
    ($infile) = $self->get_args;
  }

  my $fh = choose {
    return \*STDIN
      if !$infile && !IO::Interactive::is_interactive;

    croak 'ERROR: no input file specified'
      if !$infile;

    open my $fh, '<', $infile
      or croak sprintf "ERROR: could not open %s for reading\n%s", $infile, $OS_ERROR;

    return $fh;
  };

  if ( $self->get_pod ) {
    $markdown = Markdown::Render->pod_to_markdown($fh);
  }
  else {
    local $RS = undef;

    $markdown = <$fh>;
  }

  close $fh if $infile;

  my ( $git_user, $git_email ) = $self->get_git_user();

  my $css = $self->get_nocss ? q{} : $self->get_css;

  my $md = Markdown::Render->new(
    markdown  => $markdown,
    body      => $self->get_body,
    css       => $css,
    engine    => $self->get_engine,
    git_email => $git_email,
    git_user  => $git_user,
    html      => $self->get_html,
    mode      => $self->get_mode,
    no_title  => $self->get_no_title,
    raw       => $self->get_raw,
    render    => $self->get_render,
    title     => $self->get_title,
  );

  my $ofh = choose {
    my $outfile = $self->get_outfile;

    return *STDOUT
      if !$outfile;

    open my $fh, '>', $outfile
      or croak sprintf "ERROR: could not open %s for writing\n%s", $outfile, $OS_ERROR;

    return $fh;
  };

  eval {
    if ( $self->get_both ) {
      $md->finalize_markdown->render_markdown;

      $md->print_html(
        fh    => $ofh,
        body  => $self->get_body,
        css   => $md->get_css,
        title => $self->get_title,
      );
    }
    elsif ( $self->get_render ) {
      $md->render_markdown;
      $md->print_html(
        fh    => $ofh,
        body  => $self->get_body,
        css   => $md->get_css,
        title => $self->get_title,
      );
    }
    else {
      $md->finalize_markdown;
      print {$ofh} $md->get_markdown;
    }
  };

  croak "ERROR: $EVAL_ERROR"
    if $EVAL_ERROR;

  close $ofh if $self->get_outfile;

  return $SUCCESS;
}

########################################################################
sub main {
########################################################################

  my @option_specs = qw(
    body|B!
    both|b
    css=s
    debug
    engine=s
    help|h
    infile=s
    mode=s
    no-title
    nocss|N
    outfile=s
    pod
    raw|R
    render|r
    title=s
    version
  );

  my %commands = (
    version => \&cmd_version,
    render  => \&cmd_render,
    default => 'render'
  );

  my $cli = __PACKAGE__->new(
    option_specs    => \@option_specs,
    commands        => \%commands,
    default_options => { body => $TRUE, },
    extra_options   => [qw(git_email html)],
  );

  return $cli->run();
}

1;

__END__

=pod

=head1 NAME

Markdown::Render::CLI - Command-line documentation processing

=head1 USAGE

 markdown-render [options] [input-file]

Process Markdown directives, convert POD to Markdown, or render HTML.
Input is read from a positional filename, C<--infile>, or noninteractive
STDIN. C<--infile> takes precedence over a positional filename.
Output is written to STDOUT unless C<--outfile> is specified.

=head2 Processing modes

By default, expand Markdown directives and output Markdown:

 markdown-render README.md.in > README.md

Render HTML without expanding directives:

 markdown-render --render README.md > README.html

Expand directives and render HTML in one invocation:

 markdown-render --both README.md.in > README.html

Convert POD to Markdown and expand directives:

 markdown-render --pod lib/My/Module.pm > README.md

Use C<--pod> with C<--both> or C<--render> to produce HTML from POD.
POD conversion requires the optional L<Pod::Markdown> module.

Use the local rendering engine instead of sending Markdown to GitHub:

 markdown-render --render --engine text_markdown README.md

The local engine requires L<Text::Markdown::Discount>. If it cannot
be loaded, the utility falls back to GitHub's API.

=head2 Options

 -B, --body       wrap HTML in a document (default); --nobody for fragment
 -b, --both       interpolate directives and render HTML
     --css        stylesheet URL
     --debug      CLI debug option
     --engine     github (default) or text_markdown
 -h, --help       help
     --infile     input filename
     --mode       GitHub API mode: markdown (default) or gfm
     --no-title   omit the table of contents title
 -N, --nocss      suppress stylesheet link
     --outfile    output filename
     --pod        convert POD input to Markdown before processing
 -r, --render     render HTML without interpolating directives
 -R, --raw        return engine HTML without postprocessing or wrapper
     --title      table of contents title; also HTML title when supplied
     --version    version

=head2 Directives

See L<Markdown::Render> for the complete directive reference,
anchor normalization rules and programmatic interface.

For example, a Markdown template may contain:

 !# Project Name

 @TOC@

 ## Installation

 Installation instructions go here.

 @TOC_BACK@

 ## Usage

 Usage instructions go here.

 @TOC_BACK(Back to Index)@

The leading exclamation mark excludes the project heading from the
table of contents. Directives in recognized fenced code blocks are
preserved.

=head2 Git metadata

The utility reads C<.git/config> in the current working directory
and C<$HOME/.gitconfig> when available. Repository-local username and
email values take precedence individually. This is not a full
implementation of Git configuration discovery.

=cut
