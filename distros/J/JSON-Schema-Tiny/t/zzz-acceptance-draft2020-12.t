# vim: set ft=perl ts=8 sts=2 sw=2 tw=100 et :
use strict;
use warnings;
use if $ENV{AUTHOR_TESTING}, strictures => version => 2;
use 5.020;
use stable 0.031 'postderef';
use experimental 'signatures';
no if $ENV{AUTHOR_TESTING}, autovivification => warn => qw(fetch store exists delete);
use if "$]" >= 5.022, experimental => 're_strict';
no if "$]" >= 5.031009, feature => 'indirect';
no if "$]" >= 5.033001, feature => 'multidimensional';
no if "$]" >= 5.033006, feature => 'bareword_filehandles';
use open ':std', ':encoding(UTF-8)'; # force stdin, stdout, stderr into utf8

use List::Util 1.50 'head';
use Config;
use lib 't/lib';
use Acceptance;

BEGIN {
  my @variables = qw(AUTHOR_TESTING AUTOMATED_TESTING EXTENDED_TESTING);

  plan skip_all => 'These tests may fail if the test suite continues to evolve! They should only be run with '
      .join(', ', map $_.'=1', head(-1, @variables)).' or '.$variables[-1].'=1'
    if not grep $ENV{$_}, @variables;
}

my $version = 'draft2020-12';

my $orig_warn_handler = $SIG{__WARN__};
$SIG{__WARN__} = sub {
  return if $_[0] =~ /^no-longer-supported "dependencies" keyword present \(at location ""\): this should be rewritten as "dependentSchemas" or "dependentRequired"/;
  goto &$orig_warn_handler if $orig_warn_handler;
};

acceptance_tests(
  acceptance => {
    specification => $version,
    HAS_UNIFY ? () : (skip_dir => 'optional/format'),
  },
  evaluator => {
    specification_version => $version,
  },
  output_file => $version.'-acceptance.txt',
  test => {
    skip_tests => [
      # non-spec-compliant behaviour that should not be supported
      { file => [
          'optional/dependencies-compatibility.json',
          HAS_UNIFY ? (
            'optional/non-schemas.json',
            'optional/cross-draft.json',
          ) : 'optional/refOfUnknownKeyword.json',
        ]},
    ],
    $ENV{NO_TODO} ? () : ( todo_tests => [
      # various edge cases that are difficult to accomodate
      $Config{ivsize} < 8 ? { file => 'multipleOf.json', group_description => 'small multiple of large integer', test_description => 'any integer is a multiple of 1e-8' } : (),

      # unsupported keywords or subfeatures
      { file => [ qw(
          anchor.json
          id.json
          dynamicRef.json
          refRemote.json
          unevaluatedItems.json
          unevaluatedProperties.json
          vocabulary.json
          optional/dynamicRef.json
          optional/format-assertion.json
        ) ] },
      { file => 'defs.json', group_description => [ 'valid definition', 'validate definition against metaschema' ] },
      { file => 'not.json', group_description => 'collect annotations inside a \'not\', even if collection is disabled' },
      # only same-document, same-base JSON pointers are supported in $ref
      { file => 'ref.json', group_description => [
          'remote ref, containing refs itself',
          'Recursive references between schemas',
          'refs with relative uris and defs',
          'relative refs with absolute uris and defs',
          '$id must be resolved against nearest parent, not just immediate parent',
          'order of evaluation: $id and $ref',
          'order of evaluation: $id and $anchor and $ref',
          'order of evaluation: $id and $ref on nested schema',
          'URN base URI with URN and anchor ref',
          'URN ref with nested pointer ref',
          'ref to if',
          'ref to then',
          'ref to else',
          'ref with absolute-path-reference',
          'remote ref',
          'fragment within remote ref',
          'ref within remote ref',
          'root ref in remote ref',
          'remote ref with ref to defs',
        ] },
      { file => ['unknownKeyword.json', 'optional/unknownKeyword.json'], group_description => '$id inside an unknown keyword is not a real identifier', test_description => 'type matches second anyOf, which has a real schema in it' },
      { file => 'optional/id.json', '$id inside an enum is not a real identifier', 'exact match to enum, and type matches' },
      { file => 'optional/anchor.json', '$anchor inside an enum is not a real identifier', 'exact match to enum, and type matches' },
      { file => 'optional/cross-draft.json', group_description => [
          'refs to future drafts are processed as future drafts',
          'refs to historic drafts are processed as historic drafts' ] },
      # in Perl, ascii \s only matches [\f\n\r\t] and vertical tab
      { file => 'optional/ecmascript-regex.json', group_description => 'ECMA 262 \s matches whitespace', test_description => [
        'latin-1 non-breaking-space matches',
        'zero-width whitespace matches',
        'paragraph separator matches (line terminator)',
        'EM SPACE matches (Space_Separator)',
      ] },
      { file => 'optional/ecmascript-regex.json', group_description => 'ECMA 262 \S matches everything but whitespace', test_description => [
        'latin-1 non-breaking-space does not match',
        'zero-width whitespace does not match',
        'paragraph separator does not match (line terminator)',
        'EM SPACE does not match (Space_Separator)',
      ] },
      HAS_UNIFY ? ((map +{ %$_, file => (
          ref $_->{file} eq 'ARRAY' ? [ map +('format-'.$_.'.json'), $_->{file}->@* ]
        : 'format-'.$_->{file}.'.json') },
      { file => [ qw(
          date
          date-time
          duration
          email
          hostname
          idn-email
          idn-hostname
          ipv4
          ipv6
          iri
          iri-reference
          json-pointer
          regex
          relative-json-pointer
          time
          uri
          uri-reference
          uri-template
          uuid
        ) ] }),
      { file => [ qw(optional/format-regex.json optional/format-time.json) ] },
      ) : (), # end of unify-specific test exemptions
    ] ),
  },
);

END {
diag <<DIAG

###############################

Attention CPANTesters: you do not need to file a ticket when this test fails. I will receive the test reports and act on it soon. thank you!

###############################
DIAG
  if not is_passing;
}

done_testing;
__END__
see t/results/draft2020-12-acceptance.txt for test results
