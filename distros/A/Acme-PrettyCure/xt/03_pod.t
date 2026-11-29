use v5.44;
use Test::More;

# The POD of every module is well formed (#21). Test::Pod is a develop requirement.
eval { require Test::Pod; Test::Pod->import; 1 } or do {
    die "Test::Pod cannot be loaded: $@" if $ENV{CI};
    plan skip_all => 'Test::Pod is not installed.';
};

all_pod_files_ok(all_pod_files('lib'));
