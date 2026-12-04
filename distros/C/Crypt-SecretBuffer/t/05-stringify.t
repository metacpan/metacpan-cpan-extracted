use Test2::V0;
use Crypt::SecretBuffer qw( secret unmask_secrets_to );

my $buf= secret("test");
is( "$buf", '[REDACTED]', 'default stringify_mask' );

$buf->{stringify_mask}= '*****';
is( "$buf", '*****', 'custom stringify_mask' );

$buf->{stringify_mask}= undef;
is( "$buf", 'test', 'disable stringify_mask' );

$buf= secret;
$buf->{stringify_mask}= undef;
is( "$buf", '', 'uninitialized buffer returns empty string' );

$buf= secret(stringify_mask => "[PASSWORD]", assign => "test");
is( "$buf", '[PASSWORD]', 'attribute assigned by ctor' );
is( $buf->stringify_mask, '[PASSWORD]', 'read attribute' );
$buf->stringify_mask(undef);
is( "$buf", "test", 'unmask secret using attr setter' );

delete $buf->{stringify_mask};
is( "$buf", '[REDACTED]', 'restore default stringify_mask' );

# Regression: the unmasked scalar given to unmask_to could outlive the buffer, and then
# read freed memory.
{
   my $ref;
   {
      my $tmp= secret("supersecret" x 10);
      $tmp->unmask_to(sub { $ref= \$_[0] });
   }
   my @churn= map { "x" x 200 } 1..1000; # reuse the freed memory
   is( $$ref, '', 'unmasked scalar is empty after buffer is freed' );
}

# Regression: objects which aren't hashrefs were treated as hashes.  Now they are rejected.
{
   my $obj= bless [], 'Crypt::SecretBuffer';
   like( dies { $obj->append("abc") }, qr/must be a blessed hashref/, 'non-hash SecretBuffer dies' );
   like( dies { $obj->stringify }, qr/must be a blessed hashref/, 'stringify of non-hash dies' );
   my $span= bless \(my $x), 'Crypt::SecretBuffer::Span';
   like( dies { $span->pos }, qr/lacks 'secret_buffer_span' magic/, 'non-hash Span dies' );
}

done_testing;
