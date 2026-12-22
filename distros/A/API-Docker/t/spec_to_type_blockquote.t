#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw( tempdir );
use FindBin;

# Regression for the swagger's Markdown blockquote note, which the generator
# (maint/spec-to-type.pl, md_to_pod/md_inline) used to carry into the POD as
# a paragraph of its own text with the quote markers still in it:
#
#   > B<Note>: The information returned in this field, including the >
#   formatting of values and labels, should not be considered stable, > and
#
# (lib/API/Docker/Type/NRIInfo.pm, from spec/v1.51.yaml line 6373). In POD a
# line starting with > is nothing, and a > in the middle of a line is noise.
#
# This is its own file rather than a subtest of t/spec_to_type.t: that file
# is the byte-for-byte guard over the whole of lib/, and this one is one
# defect checked against a three-property spec written for the purpose. It
# runs the script as a program, because md_to_pod is not loadable on its own,
# and renders only the new class into a temp directory -- lib/ is not read.
#
# No daemon, no network, no fixture. It needs YAML::XS (develop-only) and the
# maint/ tooling that only a checkout carries.

my $ROOT   = File::Spec->rel2abs(File::Spec->catdir($FindBin::Bin, '..'));
my $SCRIPT = File::Spec->catfile($ROOT, 'maint', 'spec-to-type.pl');

plan skip_all => 'not a checkout; maint/ is not in a built distribution'
  unless -e File::Spec->catdir($ROOT, '.git') && -f $SCRIPT;
plan skip_all => 'YAML::XS is not installed (develop-only dependency)'
  unless eval { require YAML::XS; 1 };

my $tmp  = tempdir(CLEANUP => 1);
my $spec = File::Spec->catfile($tmp, 'spec.yaml');
open my $fh, '>', $spec or die $!;
print $fh <<'YAML';
swagger: "2.0"
info:
  version: "1.51"
definitions:
  NoteProbe:
    type: object
    description: |
      A class that exists to carry notes.
    properties:
      OnlyNote:
        type: string
        description: |
          > **Note**: Only a note, which runs on
          > over a second line, with `code` in it,
          > and a third.
      ProseThenNote:
        type: string
        description: |
          Ordinary prose that comes first.

          > **Note**: The note after a blank line.
      ProseGluedNote:
        type: string
        description: |
          Ordinary prose with no blank line after it.
          > **Note**: The note directly under the prose.
YAML
close $fh;

my $out = qx{$^X \Q$SCRIPT\E --stage \Q$tmp\E/out --spec \Q$spec\E --baseline \Q$spec\E 2>&1};
is $?, 0, 'the generator rendered the probe spec' or diag $out;

my $pm = File::Spec->catfile($tmp, 'out', 'API', 'Docker', 'Type', 'NoteProbe.pm');
my $src = do { open my $in, '<', $pm or BAIL_OUT("no $pm: $out"); local $/; <$in> };

# The POD of one attribute: what follows its =attr line up to the =cut,
# split into paragraphs.
sub paragraphs {
  my ($attr) = @_;
  my ($body) = $src =~ /^=attr \Q$attr\E\n\n(.*?)\n\n=cut/ms
    or BAIL_OUT("no =attr $attr in the generated class");
  return split /\n{2,}/, $body;
}

# B<Note> is the one place a > is legitimate: it closes a POD formatting code.
sub without_codes { my ($t) = @_; $t =~ s/B<Note>//g; $t =~ s/C<([^>]*)>/$1/g; $t }

subtest 'a description that is only a note' => sub {
  my @p = paragraphs('only_note');
  is scalar(@p), 1, 'one paragraph';
  like $p[0], qr/\AB<Note>: Only a note/, 'it starts with B<Note>:';
  unlike without_codes($p[0]), qr/>/, 'no > blockquote marker survives';
};

subtest 'a multi-line note' => sub {
  my ($p) = paragraphs('only_note');
  unlike $p, qr/^\s*>/m, 'no > at the start of a line';
  unlike without_codes($p), qr/\S\s*>|>\s*\S/, 'no > in the middle of a line';
  like $p, qr/runs on\s+over a second line, with C<code> in it,\s+and a third\.\z/,
    'all three source lines are there, joined, in order';
};

subtest 'prose followed by a blank line and a note' => sub {
  my @p = paragraphs('prose_then_note');
  is scalar(@p), 2, 'two paragraphs';
  is $p[0], 'Ordinary prose that comes first.', 'the prose stands alone';
  like $p[1], qr/\AB<Note>: The note after a blank line\.\z/,
    'the note is its own paragraph, starting with B<Note>:';
  unlike without_codes(join "\n", @p), qr/>/, 'no > survives';
};

subtest 'a note directly under prose, no blank line between' => sub {
  my @p = paragraphs('prose_glued_note');
  is scalar(@p), 2, 'two paragraphs: the note is split off the prose';
  is $p[0], 'Ordinary prose with no blank line after it.', 'the prose stands alone';
  like $p[1], qr/\AB<Note>: The note directly under the prose\.\z/,
    'the note is its own paragraph, starting with B<Note>:';
  unlike without_codes(join "\n", @p), qr/>/, 'no > survives';
};

done_testing;
