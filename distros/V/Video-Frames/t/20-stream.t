#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Video::Frames;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'stream-reference.pl'));
require(File::Spec->catfile($here, 'frames.pl'));

# Exp-Golomb codes.
{
    my @numbers = (0 .. 1000);
    my ($bytes, $bits) = Video::Frames::_golomb('ue', @numbers);
    my $want = join '', map { StreamReference::ue($_) } @numbers;
    is($bits, length $want, 'every number from 0 to 1,000 takes the bits its code has');
    is($bytes, StreamReference::packed($want), 'and is the code written out by the second making');
    @numbers = (-500 .. 500);
    ($bytes, $bits) = Video::Frames::_golomb('se', @numbers);
    $want = join '', map { StreamReference::se($_) } @numbers;
    is($bytes, StreamReference::packed($want), 'and so is every signed number from -500 to 500');
    is($bits, length $want, 'bit for bit');
    ($bytes, $bits) = Video::Frames::_golomb('ue', 4294967294);
    is($bits, 63, 'the largest number an unsigned code holds takes 63 bits');
    is(unpack('B*', $bytes), ('0' x 31) . ('1' x 32) . '0', 'thirty-one noughts and thirty-two ones');
    is_deeply([ Video::Frames::_golomb('ue', 4294967295) ], [], 'one more than that is refused');
    ($bytes, $bits) = Video::Frames::_golomb('se', 2147483647, -2147483647);
    is($bits, 126, 'the largest and the smallest signed numbers take 63 bits each');
    is_deeply([ Video::Frames::_golomb('se', -2147483648) ], [], 'and one below that is refused');
}

# The guarding byte, for every run of two noughts and a byte.
{
    my $wrong = 0;
    my @streams;
    for my $after (0 .. 255) {
        push @streams, "\x41\0\0" . chr($after) . "\x42";
        push @streams, "\0\0" . chr($after);
        push @streams, "\0\0\0\0\0" . chr($after) . "\0\0";
    }
    push @streams, "\0" x 9, "\0\0\x03\0\0\x03", "\0\x01\0\0\x02\0\0\0\x01", "\0\0", "\0", '';
    for my $stream (@streams) {
        $wrong++ if Video::Frames::_guarded($stream) ne StreamReference::guarded($stream);
    }
    is($wrong, 0, scalar(@streams) . ' streams made to hold every such run are guarded as the second making guards them');
    is(Video::Frames::_guarded("\0\0\x04\0\0\x03"), "\0\0\x04\0\0\x03\x03", 'a byte of 4 after two noughts is left alone and a byte of 3 is not');
    unlike(join("\xFF", map { Video::Frames::_guarded($_) } @streams[ 0 .. 767 ]), qr/\0\0[\x00-\x02]/, 'and no start code is left in any of them');
}

# The two parameter sets, read back field by field.
for my $case ([ 1080, 1080, 30, 70, 67, 4, 4 ], [ 16, 16, [ 30000, 1001 ], 100, 0, 0, 0 ], [ 70, 50, 25, 1, 4, 5, 7 ]) {
    my ($width, $height, $rate, $quality, $across, $right, $below) = @$case;
    my ($sps, $pps) = Video::Frames::_sets(32, width => $width, height => $height, rate => $rate, quality => $quality);
    my $s = StreamReference::sps($sps);
    my $p = StreamReference::pps($pps);
    my ($upper, $lower) = ref $rate ? @$rate : ($rate, 1);
    my %want = (
        nal_ref_idc => 3, nal_unit_type => 7, profile_idc => 66, constraint_set0_flag => 1, constraint_set1_flag => 1,
        constraint_set2_flag => 0, constraint_set3_flag => 0, constraint_set4_flag => 0, constraint_set5_flag => 0,
        reserved_zero_2bits => 0, level_idc => 32, seq_parameter_set_id => 0, log2_max_frame_num_minus4 => 0,
        pic_order_cnt_type => 2, max_num_ref_frames => 0, gaps_in_frame_num_value_allowed_flag => 0,
        pic_width_in_mbs_minus1 => $across, pic_height_in_map_units_minus1 => int(($height + 15) / 16) - 1,
        frame_mbs_only_flag => 1, direct_8x8_inference_flag => 1, frame_cropping_flag => ($right || $below ? 1 : 0),
        ($right || $below ? (frame_crop_left_offset => 0, frame_crop_right_offset => $right,
                             frame_crop_top_offset => 0, frame_crop_bottom_offset => $below) : ()),
        vui_parameters_present_flag => 1, aspect_ratio_info_present_flag => 1, aspect_ratio_idc => 1,
        overscan_info_present_flag => 0, video_signal_type_present_flag => 1, video_format => 5,
        video_full_range_flag => 0, colour_description_present_flag => 1, colour_primaries => 1,
        transfer_characteristics => 1, matrix_coefficients => 1, chroma_loc_info_present_flag => 1,
        chroma_sample_loc_type_top_field => 1, chroma_sample_loc_type_bottom_field => 1,
        timing_info_present_flag => 1, num_units_in_tick => $lower, time_scale => 2 * $upper, fixed_frame_rate_flag => 1,
        nal_hrd_parameters_present_flag => 0, vcl_hrd_parameters_present_flag => 0, pic_struct_present_flag => 0,
        bitstream_restriction_flag => 1, motion_vectors_over_pic_boundaries_flag => 1, max_bytes_per_pic_denom => 0,
        max_bits_per_mb_denom => 1, log2_max_mv_length_horizontal => 16, log2_max_mv_length_vertical => 16,
        max_num_reorder_frames => 0, max_dec_frame_buffering => 0,
    );
    my $trailing = delete $s->{trailing};
    is_deeply($s, \%want, "every field of the sequence parameter set of $width by $height is as the contract gives it");
    like($trailing, qr/\A10{0,7}\z/, 'and it ends with a one and noughts to a whole byte');
    is(ord(substr $sps, 3, 1), 32, 'the level is its fourth byte');
    $trailing = delete $p->{trailing};
    is_deeply($p, {
        nal_ref_idc => 3, nal_unit_type => 8, pic_parameter_set_id => 0, seq_parameter_set_id => 0,
        entropy_coding_mode_flag => 0, bottom_field_pic_order_in_frame_present_flag => 0, num_slice_groups_minus1 => 0,
        num_ref_idx_l0_default_active_minus1 => 0, num_ref_idx_l1_default_active_minus1 => 0, weighted_pred_flag => 0,
        weighted_bipred_idc => 0, pic_init_qp_minus26 => Video::Frames::_qp($quality) - 26, pic_init_qs_minus26 => 0,
        chroma_qp_index_offset => 0, deblocking_filter_control_present_flag => 1, constrained_intra_pred_flag => 0,
        redundant_pic_cnt_present_flag => 0,
    }, 'and every field of the picture parameter set');
    like($trailing, qr/\A10{0,7}\z/, 'which ends the same way');
}

# The head of a slice, for plain samples and for coded ones, and two IDR
# pictures in a row that differ.
{
    my @frames = map { TestFrames::frame($_, 32, 16) } qw(noise-64 bars discs);
    for my $how ([ 'plain samples', plain => 1 ], [ 'coded macroblocks', quality => 60 ], [ 'the filter off', unfiltered => 1 ]) {
        my ($what, @more) = @$how;
        my @units = StreamReference::units(Video::Frames::_stream(\@frames, width => 32, height => 16, @more));
        is(scalar @units, 5, "a stream of three frames of $what is two parameter sets and three slices");
        my ($s, $p) = (StreamReference::sps($units[0]), StreamReference::pps($units[1]));
        for my $n (0 .. 2) {
            my $head = StreamReference::slice_head($units[ 2 + $n ], $s, $p);
            my $type = delete $head->{first_mb_type};
            my $filter = $what ne 'the filter off';
            is_deeply($head, {
                nal_ref_idc => 3, nal_unit_type => 5, first_mb_in_slice => 0, slice_type => 7, pic_parameter_set_id => 0,
                frame_num => 0, idr_pic_id => $n & 1, no_output_of_prior_pics_flag => 0, long_term_reference_flag => 0,
                slice_qp_delta => 0, disable_deblocking_filter_idc => ($filter ? 0 : 1),
                ($filter ? (slice_alpha_c0_offset_div2 => 0, slice_beta_offset_div2 => 0) : ()),
            }, "frame $n: every field of its head");
            is($type, 25, 'and its first macroblock is plain samples') if $what eq 'plain samples';
        }
        unlike(join("\xFF", @units), qr/\0\0[\x00-\x02]/, 'no unit holds a start code');
    }
}

# Sizes in macroblocks.
{
    my ($sps) = Video::Frames::_sets(10, width => 1080, height => 1080);
    my $s = StreamReference::sps($sps);
    is($s->{pic_width_in_mbs_minus1} + 1, 68, '1080 is 68 macroblocks');
    is($s->{frame_crop_right_offset}, 4, 'with 4 units of cropping');
    ($sps) = Video::Frames::_sets(10, width => 16, height => 16);
    $s = StreamReference::sps($sps);
    is($s->{pic_width_in_mbs_minus1} + 1, 1, '16 is one macroblock');
    is($s->{frame_cropping_flag}, 0, 'and none');
}

# The level.
{
    is(Video::Frames::_level(68, 68, 30, 1, 0), 32, '1080 square at 30 a second is level 3.2');
    is(Video::Frames::_level(68, 68, 30, 1, 20000 * 1200), 32, 'while its bits are within the level');
    is(Video::Frames::_level(68, 68, 30, 1, 20000 * 1200 + 1), 41, 'and the next level that holds more bits when they are not');
    my @rows = Video::Frames::_level_rows();
    is(scalar @rows, 19, 'the table has nineteen levels');
    my $reached = 0;
    for my $n (0 .. $#rows) {
        my ($level, $per_second, $frame, $rate, $unit) = @{ $rows[$n] };
        # A frame of one row of macroblocks that fits the level, at a rate
        # that fills it, with a bit less than it allows.
        my $across = int sqrt($frame * 8);
        $across = $frame if $across > $frame;
        my $down = int($frame / $across) || 1;
        $down-- while $across * $down > $frame || $down * $down > $frame * 8;
        my $fps = int($per_second / ($across * $down));
        my $got = Video::Frames::_level($across, $down, $fps, 1, $rate * $unit);
        my ($fits) = grep { my $r = $rows[$_]; $across * $down <= $r->[2] && $across ** 2 <= 8 * $r->[2] && $down ** 2 <= 8 * $r->[2]
                             && $across * $down * $fps <= $r->[1] && $rate * $unit <= $r->[3] * $r->[4] } 0 .. $#rows;
        is($got, $rows[$fits][0], "a size and rate made for level $level are given the lowest level that holds them");
        $reached++ if $got == $level;
    }
    cmp_ok($reached, '>=', 15, "$reached of the nineteen rows are reached by a size and rate made for them");
    is(Video::Frames::_level(1, 256, 1, 1, 0), 40, 'a frame one macroblock wide and 256 high needs level 4, whose square root allows it');
    is(Video::Frames::_level(256, 256, 30, 1, 0), 60, 'and 4096 square needs level 6');
    is(Video::Frames::_level(256, 256, 1000, 1, 0), 62, 'what no level holds is given the highest');
}

# Quality.
is(Video::Frames::_qp(100), 12, 'quality 100 is QP 12');
is(Video::Frames::_qp(70), 22, 'quality 70 is QP 22');
is(Video::Frames::_qp(1), 47, 'quality 1 is QP 47');
is(Video::Frames::_qp(0), undef, 'quality 0 is refused');
is(Video::Frames::_qp(101), undef, 'and so is 101');

done_testing;
