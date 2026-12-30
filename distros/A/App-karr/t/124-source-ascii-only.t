#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use Path::Tiny;
use PPI;

# One source scan for three rules (k402; formerly t/124-source-ascii-only,
# t/215-pod-ascii-only and the class half of t/214-foundation-ascii-messages).
# Each candidate file is parsed once and the document handed to every scanner.

# --------------------------------------------------------------------------
# Executable code
# --------------------------------------------------------------------------

# Ticket #108: no file under lib/ or bin/ says `use utf8`, and that is
# deliberate -- CLAUDE.md puts non-ASCII in *data* and gives App::karr::Encoding
# sole ownership of every character/octet crossing. A literal non-ASCII byte in
# a source file breaks that rule silently. Without `use utf8` Perl reads the
# three bytes of an em dash (e2 80 94) as three Latin-1 characters, and the
# :encoding(UTF-8) layer enable_std_utf8() installs then encodes each of them
# again, so the user gets c3 a2 c2 80 c2 94: a stray a-circumflex and two
# control characters. App::karr::Foundation::_append_log writes that to
# .karr.log through append_utf8, so it corrupts a file on disk, not just a
# terminal.
#
# Eleven literals had drifted in that way before anyone noticed, which is why
# this test polices the class rather than the eleven sites. The cure is to spell
# the character (`"\x{2014}"`), never to add `use utf8` to the offending file.
#
# POD and comments are exempt on purpose: they are not executable, PodWeaver
# takes a separate path, and they are full of em dashes that should stay. A test
# that cried wolf over every one of those would be switched off within a week,
# so the classification has to be exact -- hence PPI, rather than a regex over
# lines, which cannot tell a `#` opening a comment from one inside a string.

# --------------------------------------------------------------------------
# POD and # ABSTRACT
# --------------------------------------------------------------------------

# Ticket #215: no non-ASCII character in POD, or in a `# ABSTRACT` line, under
# lib/ or bin/.
#
# t/124-source-ascii-only.t polices executable code and exempts POD and
# comments on purpose -- they are prose, not output, and full of em dashes
# that were fine to leave. That stayed true for comments (never rendered) but
# not for POD: PodWeaver does add `=encoding UTF-8` to every file it weaves
# (confirmed against a built dist, so podchecker's "Non-ASCII character seen
# before =encoding" warning on the bare source was a false alarm, not the
# actual bug), yet the maintainer's call is to keep POD itself plain ASCII
# regardless -- there are hundreds of interfaces that render it, and not all
# of them handle UTF-8 equally well. `# ABSTRACT` is POD too: PodWeaver weaves
# it straight into the NAME section.
#
# So this test closes exactly the gap t/124 leaves open on purpose: POD and
# `# ABSTRACT`, nothing else. A plain `#` comment or a string literal with an
# em dash is still fine -- the other two scans here already police (or
# deliberately don't police) those.

# --------------------------------------------------------------------------
# Foundation messages (ticket #214)
# --------------------------------------------------------------------------

# t/124-source-ascii-only.t polices literal non-ASCII *bytes* in source under
# lib/ and bin/, and its cure is to spell the character as "\x{2014}". This
# goes one step further for the foundation subsystem: the character itself is
# unwanted there, however it is written. Only string literals are scanned --
# not regexes, where a \x{...} is a perfectly good way to match a byte range,
# and not comments or POD, which are prose and keep their dashes.

my %DOCUMENT;

sub document {
  my ($file) = @_;
  return $DOCUMENT{"$file"} //= PPI::Document->new("$file")
    || die "PPI could not parse $file: " . PPI::Document->errstr . "\n";
}

# Tokens whose content never reaches a filehandle as program output.
my %CODE_EXEMPT = map { $_ => 1 } qw(
  PPI::Token::Pod
  PPI::Token::Comment
  PPI::Token::End
  PPI::Token::Data
);

# Every non-ASCII byte in executable code in $file, as { line, kind, text }.
sub scan_code {
  my ($file) = @_;
  # A file that holds no non-ASCII byte has nothing to report, whatever its
  # tokens are; parsing it is most of this test's cost (k402).
  return unless path($file)->slurp_raw =~ /[^\x00-\x7f]/;
  my $doc = document($file);
  my @found;
  $doc->find( sub {
    my (undef, $el) = @_;
    return 0 unless $el->isa('PPI::Token');
    return 0 if $CODE_EXEMPT{ ref $el };

    # A here-doc keeps its body out of ->content (that holds only the `<<"EOT"`
    # marker), so the body needs asking for by name. Checked, not assumed: a
    # scanner that only read ->content would report a clean tree while a
    # here-doc full of literal em dashes printed straight to the terminal.
    my @text = $el->content;
    push @text, $el->heredoc if $el->isa('PPI::Token::HereDoc');

    for my $t (@text) {
      next unless defined $t && $t =~ /[^\x00-\x7f]/;
      push @found, {
        line => $el->line_number,
        kind => ref $el,
        text => $t,
      };
      last;
    }
    return 0;
  } );
  return @found;
}

# Render a finding with the offending bytes spelled out, so a failure names the
# character to replace instead of printing mojibake back at the reader.
sub describe_code {
  my ($file, $f) = @_;
  ( my $shown = $f->{text} ) =~ s/([^\x20-\x7e\n])/sprintf '<%02x>', ord $1/ge;
  $shown =~ s/\n.*\z/ .../s;
  return sprintf '%s:%s [%s] %s', $file, $f->{line} // '?', $f->{kind}, $shown;
}

# Locations where a non-ASCII character in POD/`# ABSTRACT` is content, not
# prose, and must not be flattened to an ASCII lookalike -- e.g. a
# character-encoding walkthrough that has to show a real byte, not a
# description of one. Keyed by "file:line" from PPI's ->line_number.
#
# Empty right now: the #215 sweep found only prose punctuation (65 em dashes,
# two ellipses, one arrow, one multiplication sign), all of it replaceable
# with "--", "...", "->" and "x" respectively -- including in Encoding.pm and
# Cmd/Repair.pm, the two files that talk about character encoding and were
# checked most closely for exactly this possibility. Both use `C<"\x{fc}ber">`
# style escapes to show bytes, never a literal non-ASCII character, so nothing
# there qualified.
my %POD_EXEMPT = (
  # 'lib/App/karr/Encoding.pm:123' => 'reason the character itself is content',
);

# Every non-ASCII character on its own line inside a PPI::Token::Pod, or a
# `# ABSTRACT:` PPI::Token::Comment, in $file.
sub scan_pod {
  my ($file) = @_;
  # A file that holds no non-ASCII byte has nothing to report, whatever its
  # tokens are; parsing it is most of this test's cost (k402).
  return unless path($file)->slurp_raw =~ /[^\x00-\x7f]/;
  my $doc = document($file);
  my @found;
  $doc->find( sub {
    my ( undef, $el ) = @_;
    my $is_pod      = $el->isa('PPI::Token::Pod');
    my $is_abstract = $el->isa('PPI::Token::Comment')
      && $el->content =~ /^#\s*ABSTRACT:/;
    return 0 unless $is_pod || $is_abstract;

    my $start = $el->line_number;
    my @lines = split /\n/, $el->content, -1;
    for my $i ( 0 .. $#lines ) {
      next unless $lines[$i] =~ /[^\x00-\x7f]/;
      push @found, {
        line => $start + $i,
        kind => $is_abstract ? 'ABSTRACT' : 'POD',
        text => $lines[$i],
      };
    }
    return 0;
  } );
  return @found;
}

# Render a finding with the offending bytes spelled out, so a failure names
# the character to replace instead of printing mojibake back at the reader.
sub describe_pod {
  my ( $file, $f ) = @_;
  ( my $shown = $f->{text} ) =~ s/([^\x20-\x7e])/sprintf '<%02x>', ord $1/ge;
  return sprintf '%s:%s [%s] %s', $file, $f->{line}, $f->{kind}, $shown;
}

# Report the offending bytes by name rather than printing mojibake back.
sub spell {
  my ($text) = @_;
  ( my $shown = $text ) =~ s/([^\x20-\x7e\n])/sprintf '<%02x>', ord $1/ge;
  return $shown;
}

my %LITERAL = map {; ( "PPI::Token::$_" => 1 ) } (
  'Quote::Single', 'Quote::Double', 'Quote::Literal', 'Quote::Interpolate',
  'QuoteLike::Words', 'HereDoc',
);

# Every non-ASCII character in a string literal of $file, raw or escaped.
sub scan_messages {
  my ($file) = @_;
  # A literal can only offend with a non-ASCII byte or an escape spelling one.
  return unless path($file)->slurp_raw =~ /[^\x00-\x7f]|\\x|\\N\{/;
  my $doc = document($file);
  my @found;
  $doc->find( sub {
    my ( undef, $el ) = @_;
    return 0 unless $el->isa('PPI::Token');
    return 0 unless $LITERAL{ ref $el };

    # A here-doc's body is not in ->content -- that holds the << marker only.
    my $text = $el->content;
    $text .= join '', $el->heredoc if $el->isa('PPI::Token::HereDoc');

    my @why;
    push @why, 'a literal non-ASCII byte' if $text =~ /[^\x00-\x7f]/;
    push @why, "\\x{$_}"
      for grep { hex($_) > 0x7f } $text =~ /\\x\{([0-9a-fA-F]+)\}/g;
    push @why, "\\x$_"
      for grep { hex($_) > 0x7f } $text =~ /\\x([0-9a-fA-F]{2})/g;
    push @why, '\\N{...}' if $text =~ /\\N\{/;
    return 0 unless @why;

    push @found, {
      line => $el->line_number,
      why  => join( ', ', @why ),
      text => spell($text),
    };
    return 0;
  } );
  return @found;
}

# --------------------------------------------------------------------------
# Each scanner has to be able to fail, and has to leave the rest alone. All
# three are proven against fixtures before they are pointed at the
# distribution: a green result below is only worth having if these pass.
# --------------------------------------------------------------------------

my $tmp = Path::Tiny->tempdir;

subtest 'code: the scanner catches non-ASCII in executable code' => sub {
  # "\xe2\x80\x94" is the em dash written as the three separate Latin-1
  # characters Perl actually sees in a source file that lacks `use utf8` --
  # i.e. exactly the bug, byte for byte.
  my $bad = $tmp->child('Bad.pm');
  $bad->spew_raw( join '',
    "package Bad;\n",
    "my \$msg = \"skip \xe2\x80\x94 no board\";\n",
    "my \$doc = <<'EOT';\n",
    "here \xe2\x80\x94 doc\n",
    "EOT\n",
    "1;\n",
  );

  my @found = scan_code($bad);
  is( scalar @found, 2, 'both the string literal and the here-doc body are caught' )
    or diag( join "\n", map { describe_code( $bad, $_ ) } @found );
  is $found[0]{line}, 2, 'the string literal is reported on its own line';
  like $found[0]{kind}, qr/Quote/, '...and identified as a quoted string';
  is $found[1]{kind}, 'PPI::Token::HereDoc', 'the here-doc body is caught too';
};

subtest 'code: the scanner leaves POD, comments and __END__ alone' => sub {
  my $good = $tmp->child('Good.pm');
  $good->spew_raw( join '',
    "package Good;\n",
    "# a comment \xe2\x80\x94 with a dash\n",
    "\n",
    "=head1 NAME\n",
    "\n",
    "Good \xe2\x80\x94 pod prose with a dash\n",
    "\n",
    "=cut\n",
    "\n",
    "my \$msg = 'plain ascii';\n",
    "1;\n",
    "__END__\n",
    "trailing \xe2\x80\x94 matter\n",
  );

  # Guard against a vacuous pass: if the fixture lost its non-ASCII bytes the
  # subtest below would succeed while proving nothing.
  like $good->slurp_raw, qr/[^\x00-\x7f]/,
    'the fixture really does carry non-ASCII bytes';

  my @found = scan_code($good);
  is( scalar @found, 0, 'none of them are reported' )
    or diag( join "\n", map { describe_code( $good, $_ ) } @found );
};

subtest 'POD: the scanner catches non-ASCII in POD and # ABSTRACT' => sub {
  # "\xe2\x80\x94" is the em dash written as the three separate Latin-1 bytes
  # a source file without `use utf8` actually holds.
  my $bad = $tmp->child('BadPod.pm');
  $bad->spew_raw( join '',
    "# ABSTRACT: does a thing \xe2\x80\x94 badly\n",
    "package Bad;\n",
    "\n",
    "=head1 DESCRIPTION\n",
    "\n",
    "Prose with an em dash \xe2\x80\x94 right here.\n",
    "\n",
    "=cut\n",
    "\n",
    "1;\n",
  );

  my @found = scan_pod($bad);
  is( scalar @found, 2, 'both the ABSTRACT line and the POD prose are caught' )
    or diag( join "\n", map { describe_pod( $bad, $_ ) } @found );
  is $found[0]{line}, 1, 'the ABSTRACT line is reported on its own line';
  is $found[0]{kind}, 'ABSTRACT', '...and identified as the ABSTRACT comment';
  is $found[1]{kind}, 'POD', 'the POD prose is identified as POD';
};

subtest 'POD: the scanner leaves comments and string literals alone' => sub {
  my $good = $tmp->child('GoodPod.pm');
  $good->spew_raw( join '',
    "# ABSTRACT: does a thing\n",
    "package Good;\n",
    "\n",
    "# a plain comment with an em dash \xe2\x80\x94 stays as it is\n",
    "my \$msg = \"a string literal with an em dash \xe2\x80\x94 too\";\n",
    "\n",
    "=head1 DESCRIPTION\n",
    "\n",
    "Plain ASCII prose, nothing to report.\n",
    "\n",
    "=cut\n",
    "\n",
    "1;\n",
  );

  # Guard against a vacuous pass: if the fixture lost its non-ASCII bytes the
  # subtest below would succeed while proving nothing.
  like $good->slurp_raw, qr/[^\x00-\x7f]/,
    'the fixture really does carry non-ASCII bytes';

  my @found = scan_pod($good);
  is( scalar @found, 0, 'none of them are reported' )
    or diag( join "\n", map { describe_pod( $good, $_ ) } @found );
};

subtest 'foundation messages: the scanner can fail, and leaves prose alone' => sub {

  my $bad = $tmp->child('BadMessage.pm');
  $bad->spew_utf8( join '',
    "package Bad;\n",
    "warn \"skip \\x{2014} no board\\n\";\n",
    "1;\n",
  );
  my @found = scan_messages($bad);
  is scalar @found, 1, 'an escaped em dash in a message is caught'
    or diag explain \@found;
  is $found[0]{line}, 2, '...on its own line';
  like $found[0]{why}, qr/2014/, '...naming the character';

  my $good = $tmp->child('GoodMessage.pm');
  $good->spew_utf8( join '',
    "package Good;\n",
    "# a comment \\x{2014} with an escape\n",
    "\n",
    "=head1 NAME\n",
    "\n",
    "Good \\x{2014} pod prose\n",
    "\n",
    "=cut\n",
    "\n",
    "my \$re = qr/[\\x{80}-\\x{ff}]/;\n",
    "warn \"skip -- no board\\n\";\n",
    "1;\n",
  );
  is scalar( scan_messages($good) ), 0,
    'a comment, POD and a character-class regex are not'
    or diag explain [ scan_messages($good) ];
};

# --------------------------------------------------------------------------
# The distribution itself.
# --------------------------------------------------------------------------

my @files;
path('lib')->visit(
  sub { my ($p) = @_; push @files, "$p" if $p->is_file && $p =~ /\.pm\z/ },
  { recurse => 1 },
);
push @files, map { "$_" } grep { $_->is_file } path('bin')->children;
@files = sort @files;

cmp_ok scalar @files, '>=', 2, 'found source files to scan'
  or BAIL_OUT('nothing to scan -- run this from the distribution root');
ok scalar( grep { m{lib/App/karr/Cmd/Context\.pm\z} } @files ),
  'the sweep reaches lib/App/karr/Cmd/Context.pm';
ok scalar( grep { m{bin/karr\z} } @files ), 'the sweep reaches bin/karr';

ok scalar( grep { m{lib/App/karr/Encoding\.pm\z} } @files ),
  'the sweep reaches lib/App/karr/Encoding.pm';
ok scalar( grep { m{bin/karr-foundation\z} } @files ),
  'the sweep reaches bin/karr-foundation';

my @foundation = grep { m{\Alib/App/karr/Foundation(?:\.pm\z|/[^/]+\.pm\z)} } @files;
cmp_ok scalar @foundation, '>=', 8, 'found the foundation sources to scan'
  or BAIL_OUT('run this from the distribution root');

my ( @code_offenders, @pod_offenders, @message_offenders );
for my $file (@files) {
  push @code_offenders, describe_code( $file, $_ ) for scan_code($file);
  for my $f ( scan_pod($file) ) {
    next if $POD_EXEMPT{"$file:$f->{line}"};
    push @pod_offenders, describe_pod( $file, $f );
  }
  delete $DOCUMENT{$file} unless grep { $_ eq $file } @foundation;
}
for my $file (@foundation) {
  push @message_offenders, "$file:$_->{line} [$_->{why}] $_->{text}"
    for scan_messages($file);
}

is scalar @code_offenders, 0,
  'no non-ASCII in executable code under lib/ and bin/ (ticket #108)'
  or diag(
    "Spell the character instead of pasting it -- \"\\x{2014}\" for an em dash.\n"
    . "Do NOT add `use utf8`: it would make the file an exception to the rule\n"
    . "that App::karr::Encoding owns every character/octet crossing.\n"
    . join( "\n", map { "  $_" } @code_offenders )
  );

is scalar @pod_offenders, 0,
  'no non-ASCII in POD or # ABSTRACT under lib/ and bin/ (ticket #215)'
  or diag(
    "Non-ASCII in POD renders inconsistently across the many interfaces that\n"
    . "show it -- replace with the ASCII equivalent (em dash -> '--', ellipsis\n"
    . "-> '...', arrow -> '->', multiplication sign -> 'x'), or add a reasoned\n"
    . "entry to %EXEMPT above if the character itself is the content.\n"
    . join( "\n", map { "  $_" } @pod_offenders )
  );

is scalar @message_offenders, 0, 'every foundation message is plain ASCII (ticket #214)'
  or diag(
    "Write it in ASCII: \"--\" says what an em dash says here, and the\n"
    . "message reaches a STDERR that an in-process caller never gave an\n"
    . ":encoding(UTF-8) layer to.\n"
    . join( "\n", map { "  $_" } @message_offenders )
  );

done_testing;
