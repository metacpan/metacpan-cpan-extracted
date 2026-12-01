use v5.36;
use Test::More;

eval { require Test::Pod; Test::Pod->import; 1 } or plan skip_all => 'Test::Pod required';

all_pod_files_ok();
