use v5.26;
use warnings;
use feature qw(signatures);
use Test2::V0;
no warnings qw(experimental::signatures); # Test2::V0 turns all warnings on
use JSON::PP qw(decode_json);
use FindBin;

use Perlier::Formatter;

# Every node type with children must have a rule: a printer of its own,
# verbatim, or a spacing rule for generic printing. A grammar update that
# brings new node types fails here, instead of formatting them by accident.
my $file = "$FindBin::RealBin/../vendor/tree-sitter-perl/src/node-types.json";
my $types = decode_json(
  do {
    open my $fh, '<', $file or die "$file: $!";
    local $/;
    <$fh>;
  },
);

# Only ever inside nodes kept verbatim
my %INSIDE_VERBATIM = map { $_ => 1 } qw(
  string_content regexp_content replacement transliteration_content
);

my @missing = grep {
  !Perlier::Formatter::has_printer($_) &&
    !defined Perlier::Formatter::generic_rule($_) &&
    !$INSIDE_VERBATIM{$_} &&
    $_ ne 'source_file'
}
  map { $_->{type} }
  grep { $_->{named} && !$_->{subtypes} && ($_->{children} || $_->{fields}) }
  @$types;

is \@missing, [], 'every node type has a rule';

done_testing;
