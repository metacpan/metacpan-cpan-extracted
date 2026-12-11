use v5.36;
use Test::More;

eval { require Test::Pod::Coverage; Test::Pod::Coverage->VERSION(1.08); 1 }
    or plan skip_all => 'Test::Pod::Coverage 1.08 is needed for this test';
eval { require Pod::Coverage::TrustPod; 1 }
    or plan skip_all => 'Pod::Coverage::TrustPod is needed for this test';

# Internal modules and the tie interface document themselves as a whole.
Test::Pod::Coverage::all_pod_coverage_ok({
    coverage_class => 'Pod::Coverage::TrustPod',
    also_private   => [ qr/\A(?:TIEHASH|FETCH|STORE|EXISTS|DELETE|CLEAR|FIRSTKEY|NEXTKEY|SCALAR)\z/ ],
});
