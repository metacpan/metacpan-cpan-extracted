use v5.40;
use Test2::V0;
use lib 't/lib';
use PerCUDATest;
use PerCUDA ();
use PerCUDA::Engine::GPU;
use PerCUDA::Compiler;

# Looking for a GPU and configuring a package must leave the caller's $@
# alone (an eval of the caller may be unwinding or about to be inspected).

sub keeps ($name, $code) {
    eval { die "boom\n" };
    $code->();
    is $@, "boom\n", $name;
}

keeps 'context_available' => sub { PerCUDA::Engine::GPU->context_available };

# a device that does not exist makes the lookup fail, which uses eval inside
keeps 'context_available of a missing device' => sub { PerCUDA::Engine::GPU->context_available(9999) };

# a missing CUDA::DriverAPI makes the lookup fail, which uses eval inside
keeps 'devices' => sub { PerCUDA->devices };

# an int row tries pack first, which dies on inf and nan; the error that follows is the caller's own
keeps 'array with inf in an int array' => sub {
    local $@;
    eval { PerCUDA::array([ 1, 9**9**9, 3 ], type => 'int') }
};
keeps 'array with text in a float array' => sub {
    local $@;
    eval { PerCUDA::array([ 1, 'abc', 3 ]) }
};
keeps 'array of floats' => sub { PerCUDA::array([ 1, 2, 3 ]) };
keeps 'array of ints'   => sub { PerCUDA::array([ 1, 2, 3 ], type => 'int') };

# no home directory: the cache directory lookup
keeps 'the cache directory lookup' => sub { local $ENV{HOME} = ''; PerCUDA::Compiler::default_cache_dir() };

for my $engine (both_engines()) {
    keeps "configure(engine => $engine)"     => sub { PerCUDA::configure(engine => $engine) };
    keeps "configure({ engine => $engine })" => sub { PerCUDA::configure({ engine => $engine }) };
}
keeps 'configure(a context)' => sub { PerCUDA::configure(PerCUDA->context(engine => 'perl')) };

sub k ($in, $out) { my $i = thread_index(); $out->[$i] = $in->[$i] }
keeps "new (engine => $_)" => sub { PerCUDA->new(source => \&k, engine => $_) }
    for both_engines();

# runs and device array operations go through PerCUDA::Engine::attempt
for my $engine (both_engines()) {
    my $runner = PerCUDA->new(source => \&k, engine => $engine);
    keeps "run (engine => $engine)" => sub { $runner->run(in => [ 1, 2, 3 ], out => [ 0, 0, 0 ]) };
    my $array = $runner->array([ 1, 2, 3 ], type => 'float');
    keeps "array->set (engine => $engine)"  => sub { $array->set([ 4, 5, 6 ]) };
    keeps "array->fill (engine => $engine)" => sub { $array->fill(0) };
    keeps "array->get (engine => $engine)"  => sub { $array->get };
}

# the error of a bad call is still reported, not the old $@
eval { die "boom\n" };
like dies { PerCUDA::configure(engine => 'nope') },
    qr/engine/, 'configure still reports its errors';

done_testing;
