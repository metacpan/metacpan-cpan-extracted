use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Test::More;

BEGIN {
    plan skip_all => 'Devel::Leak is not installed'
        unless eval { require Devel::Leak; 1 };
}
use Vips::Image;
use VipsTest;

VipsTest::needs('.jpg', '.png');

my $data = VipsTest::input_data();

my %cases = (
    "new_from_file" => sub {
        Vips::Image->new_from_file(VipsTest::input_file());
    },
    "new_from_buffer + write_to_buffer" => sub {
        Vips::Image->new_from_buffer($data, '')->write_to_buffer('.png');
    },
    "operators" => sub {
        my $x = Vips::Image->xyz(16, 16)->extract_band(0);
        my $y = ($x + 1) * 2 - $x / 3;
        $y->getpoint(1, 1);
    },
    "optional outputs" => sub {
        Vips::Image->xyz(16, 16)->max(x => 1, y => 1);
    },
    "metadata" => sub {
        my $img = Vips::Image->black(4, 4)->mutate(sub {
            $_[0]->set('a', 1);
            $_[0]->set_type('blob', 'b', 'xyz');
        });
        $img->get('b');
        my @f = $img->get_fields;
    },
    "custom source" => sub {
        Vips::Image->new_from_source(VipsTest::callback_source($data, seek => 0), '')->avg;
    },
    "fetch" => sub {
        Vips::Image->xyz(16, 16)->fetch(2, 2, 4, 4);
    },
    "write_to_memory" => sub {
        Vips::Image->xyz(16, 16)->write_to_memory;
    },
    "draw outside mutate" => sub {
        Vips::Image->black(8, 8)->draw_rect(255, 0, 0, 2, 2);
    },
    "failed build" => sub {
        eval { Vips::Image->black(8, 8)->extract_area(0, 0, 100, 100) };
        $@ = '';    # the Vips::Error object is not a leak
    },
    "bad argument" => sub {
        eval { Vips::Image->black(8, 8)->flip(99) };
        $@ = '';
    },
    "progress" => sub {
        Vips::Image->black(64, 64)->with_progress(sub { 1 })->write_to_memory;
    },
);

# Run every case once first: introspection data and libvips caches are
# filled on the first call.
$_->() for values %cases;
Vips::cache_set_max(0);

for my $name (sort keys %cases) {
    leaks_ok($name, $cases{$name});
}

done_testing();

########################################################################################################

# The case runs several times: a leak grows with every call. Both counts
# come from NoteSV, which only counts; CheckSV would also dump every new SV
# to STDERR (rerun a failing case with CheckSV to see them).
sub leaks_ok {
    my ($test, $sub) = @_;

    my ($before, $after);
    my $count_before = Devel::Leak::NoteSV($before);
    $sub->() for 1 .. 3;
    my $count_after = Devel::Leak::NoteSV($after);
    is($count_after - $count_before, 0, "no SV leaks in $test");
}
