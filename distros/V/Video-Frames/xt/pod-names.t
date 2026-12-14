#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Video::Frames;

# The documentation held to the sources: every name metadata is given
# under is in it, and every message a function of the surface croaks is
# under ERRORS.

plan skip_all => 'author test: set RELEASE_TESTING' unless $ENV{RELEASE_TESTING} || $ENV{AUTHOR_TESTING};

sub slurp { my ($file) = @_; open my $in, '<', $file or return; local $/; return scalar <$in> }

my $pod = slurp('lib/Video/Frames.pm') or plan skip_all => 'the sources are not here';
$pod =~ s/\A.*?^__END__$//ms;
# A name is in the documentation where it is marked as code, heads an
# item, or stands in a table of names.
my %coded = map { $_ => 1 } $pod =~ /C<([^<>]+)>/g;
$coded{$_} = 1 for map { split /[\s,]+/ } $pod =~ /^=item (.*)$/mg;
$coded{$_} = 1 for map { split ' ' } $pod =~ /^ {4}([a-z_ ]+)$/mg;
$coded{$_} = 1 for $pod =~ /\b([a-z_]+) =>/g;

my @rows = Video::Frames::_tags();
my @tags = map { $_->[0] } grep { ref } @rows;
my @rest = grep { !ref } @rows;
my @heads = @rest[ grep { $_ % 2 == 0 } 0 .. $#rest ];
cmp_ok(scalar(@tags), '>=', 29, scalar(@tags) . ' tags and ' . scalar(@heads) . ' fields of the header are in the engine');
is_deeply([ grep { !$coded{$_} } @tags ], [], 'every tag is named in the documentation');
is_deeply([ grep { !$coded{$_} } @heads ], [], 'and every field of the header');
is_deeply([ grep { !$coded{$_} } qw(own unknown keys xmp chapters frame_data data_id meta to clear) ], [], 'and each other name a hash or a call takes');

# The messages under ERRORS. An item that is followed by "And the same
# for" stands for itself with each name that sentence gives in the place
# of one of its first three words.
my ($errors) = $pod =~ /^=head1 ERRORS\n(.*?)^=head1 /ms;
my @items;
for my $part (split /^=item /m, $errors // '') {
    my ($item, $after) = $part =~ /\AC<(.*?)>\s*\n(.*)\z/s or next;
    s/E<gt>/>/g, s/E<lt>/</g for $item;
    push @items, $item;
    my ($same) = $after =~ /^And the same for (.*?)\.(?:\s|\z)/ms or next;
    for my $name ($same =~ /C<([^<>]+)>/g) {
        my @words = split / /, $item;
        for my $n (0 .. ($#words < 2 ? $#words : 2)) {
            my @with = @words;
            $with[$n] = $with[$n] =~ /:\z/ ? "$name:" : $name;
            push @items, "@with";
        }
    }
}
cmp_ok(scalar(@items), '>=', 40, scalar(@items) . ' messages are under ERRORS, with those that stand for others');

my %source;
for my $file ('Frames.xs', map { "xs/$_.xs" } qw(surface writer reader player meta)) {
    my $text = slurp($file) or next;
    while ($text =~ /\bcroak\(\s*((?:"(?:[^"\\]|\\.)*"\s*)+)/g) {
        $source{ join '', $1 =~ /"((?:[^"\\]|\\.)*)"/g } = 1;
    }
    while ($text =~ /static const char \*const words = "((?:[^"\\]|\\.)*)"/g) {
        $source{$1} = 1;
    }
}
delete $source{'%s'};
delete $source{$_} for grep { /^_/ } keys %source;
# What only the doors of the tests say.
delete $source{$_} for 'a reference is not bytes', '%s: frames are a list', '%s: frame %ld is not there', '%s: items are a list', '%s: item %ld is not a hash', '%s: %s of item %ld is a whole number';

# A message of the sources is in the documentation where an item is its
# words, with any words at all where the sources put a name or a number
# in.
my @missing;
for my $words (sort keys %source) {
    my $p = join '.+', map { quotemeta } split /%(?:s|lu|ld|d|u)/, $words, -1;
    push @missing, $words unless grep { /\A$p\z/s } @items;
}
is_deeply(\@missing, [], 'every message the surface croaks is under ERRORS') or diag(join "\n", @missing);

done_testing;
