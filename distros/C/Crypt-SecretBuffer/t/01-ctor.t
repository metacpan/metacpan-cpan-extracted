use Test2::V0;
use Crypt::SecretBuffer qw( secret );

# Regression: new() kept a stale stack pointer if a method called by a
# (key => value) argument caused perl's stack to be reallocated.
# This runs first, before anything else has grown perl's stack.
{
   no warnings 'once';
   # map pushes all elements onto perl's stack, forcing it to grow.  The other allocations
   # make it likely that the stack must move to a new address.
   my $n= 200_000; # not a constant, so the list is built on the stack at runtime
   local *Crypt::SecretBuffer::_test_grow_stack= sub {
      my @keep= map [$_], 1..50;
      my @x= map $_, 1..$n;
      scalar @x;
   };
   my @ret= (1, 2, Crypt::SecretBuffer->new(_test_grow_stack => 1, assign => 'xyz'), 3);
   is( scalar @ret, 4, 'ctor with stack realloc returned one value' );
   ok( ref $ret[2] && $ret[2]->memcmp('xyz') == 0, 'ctor with stack realloc applied attributes' );
}

my $buf= Crypt::SecretBuffer->new("test");
is( $buf->length, 4, 'buf->length' );

my $clone= secret($buf);
is( $clone->length, 4, 'clone->length' );

subtest no_args => sub {
   my $buf= secret();
   isa_ok( $buf, 'Crypt::SecretBuffer' );
   is( $buf->length, 0, 'empty' );
};

my %perl_internal= map +($_ => 1), qw( isa can import bootstrap dl_load_flags );
subtest clean_namespace => sub {
   my $ns= \%Crypt::SecretBuffer::;
   my @public= qw( append append_asn1_der_length append_base128be append_base128le
      append_console_line append_lenprefixed append_pack append_random append_read append_sysread as_pipe
      assign capacity clear index len length load_file memcmp new rindex save_file scan span
      splice stringify stringify_mask substr syswrite unmask_to write_async );
   is( [ grep /^[a-z]/ && !$perl_internal{$_}, sort keys %$ns ], \@public )
      or diag explain $ns;
};

done_testing;
