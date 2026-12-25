use v5.40;
use Config;
use Test2::V0;

BEGIN {
    skip_all 'perl without ithreads' unless $Config{useithreads};
}
use threads;
use lib 't/lib';
use PerCUDATest;
use PerCUDA qw(configure);

# ithreads are not supported: using PerCUDA in a thread dies with one clear
# message, and the main thread is not affected.

configure(engine => 'perl');

sub double : GPU ($in, $out) {
    my $i = thread_index();
    $out->[$i] = $in->[$i] * 2;
}

my $made = PerCUDA->new(source => \&double, engine => 'perl');
is double([ 1, 2 ], []), [ 2, 4 ], 'main: a :GPU sub runs';

my $thread = threads->create(
    sub {
        my %error;
        my %try = (
            'a :GPU sub'           => sub { double([ 1, 2 ], []) },
            'new'                  => sub { PerCUDA->new(source => \&double, engine => 'perl') },
            'a runner made before' => sub { $made->run([ 1, 2 ], []) },
            'runner()'             => sub { PerCUDA::runner(\&double) },
            'array()'              => sub { PerCUDA::array(dims => [2]) },
            'configure()'          => sub { configure(engine => 'perl') },
            'context'              => sub { PerCUDA->context(engine => 'perl') },
            'synchronize'          => sub { $made->synchronize },
        );
        for my $name (sort keys %try) {
            my $ok = eval { $try{$name}->(); 1 };
            $error{$name} = $ok ? 'no error' : $@ =~ s/\n.*//sr;
        }
        return \%error;
    }
);
my $error = $thread->join;

for my $name (sort keys %$error) {
    like $error->{$name},
        qr/\APerCUDA: ithreads are not supported: use PerCUDA in the main thread/, "thread: $name dies clearly";
}

is double([ 3, 4 ], []),     [ 6, 8 ], 'main after the thread: a :GPU sub still runs';
is $made->run([ 1, 2 ], []), [ 2, 4 ], 'and the runner';

done_testing;
