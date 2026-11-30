#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Picture::Lock;

# t/data/oracle.txt was written by a program that shares nothing with this
# dist: another language, another library's BLAKE2b, another program's
# Argon2id, ChaCha20 and Poly1305, and a reading of the contracts by someone
# who saw neither the engine nor the two readings in Perl. Its inputs are its
# own choice. Every line is put to the engine, and to whichever of the two
# Perl readings covers its kind, on the engine's own hash, seal and key
# derivation.

my $engine = do './t/vector-engine.pl'
    or die 'cannot load t/vector-engine.pl: ' . ($@ || $!);
my $keys = do './t/keys-reference.pl'
    or die 'cannot load t/keys-reference.pl: ' . ($@ || $!);
my $password = do './t/password-reference.pl'
    or die 'cannot load t/password-reference.pl: ' . ($@ || $!);
my ($answer, $differences, $prim) = @{$engine}{qw(answer differences primitives)};

sub inputs { my ($fields) = @_; return { map { $_ => $fields->{$_} } grep { !/\Awant/ } keys %$fields } }

my @vectors = $engine->{read_file}->('t/data/oracle.txt');
my (%kinds, %rules, @unknown, @wrong, @first, @second);
for my $vector (@vectors) {
    my ($name, $kind, $fields) = @{$vector}{qw(name kind fields)};
    $kinds{$kind}++;
    $rules{ $fields->{want} }++;
    if (!$engine->{knows}->($kind)) {
        push @unknown, "$name is a $kind";
        next;
    }
    push @wrong, map { "$name: $_" } $differences->($fields, $answer->($kind, $fields));

    my $header  = $kind =~ /\A(?:header-|stream-key\z)/;
    my $theirs  = $header
        ? $keys->{answer}->($prim, $kind, inputs($fields))
        : $password->{answer}->({ argon2id => $prim->{argon2id} }, $kind, inputs($fields));
    my %keys    = map { $_ => 1 } grep { /\Awant/ } keys %$fields, keys %$theirs;
    my @parted  = map { "$name: $_ is " . ($fields->{$_} // 'not there') . ' and the reading in Perl has ' . ($theirs->{$_} // 'none') }
        grep { ($fields->{$_} // "\0") ne ($theirs->{$_} // "\0") } sort keys %keys;
    push @{ $header ? \@first : \@second }, @parted;
}

is_deeply(\@unknown, [], 'every line of t/data/oracle.txt is of a kind this test knows');
cmp_ok(scalar @vectors, '>=', 100, 'the vectors are there (' . scalar(@vectors) . ')');
for my $kind (qw(header-build header-read header-open header-rekey stream-key password-build password-read
        password-validate password-stale password-rehash password-dummy clicks-text base64 base64-decode)) {
    ok($kinds{$kind}, "there are $kind vectors" . ($kinds{$kind} ? " ($kinds{$kind})" : ''));
}
cmp_ok(scalar(grep { $_ ne 'ok' } keys %rules), '>=', 15, 'and many of them are refusals, by ' . scalar(grep { !/\A(?:ok|[01])\z/ } keys %rules) . ' rules');
is_deeply(\@wrong, [], 'the engine gives what the outside program gives: every header, every key, every string and every refusal');
is_deeply(\@first, [], 'the reading of the key schedule in Perl gives it too, rule for rule');
is_deeply(\@second, [], 'and so does the reading of the stored password');

done_testing;
