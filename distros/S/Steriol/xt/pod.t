use v5.36;
use Test::More;

eval { require Test::Pod; Test::Pod->VERSION(1.41); 1 }
    or plan skip_all => 'Test::Pod 1.41 is needed for this test';
Test::Pod::all_pod_files_ok(Test::Pod::all_pod_files(qw(lib script)));
