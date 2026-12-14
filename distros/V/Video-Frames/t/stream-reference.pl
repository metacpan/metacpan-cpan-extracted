use 5.010;
use strict;
use warnings;

# The stream a second time: Exp-Golomb codes written out from their
# definition, the guarding byte, and a reader of both parameter sets and of
# the head of a slice, written from the standard's syntax tables.

package StreamReference;

# An unsigned code is the number plus one in binary, with as many noughts
# before it as it has bits after its first. A signed one counts 1, -1, 2,
# -2 and so on from 1, and 0 is 0.
sub ue {
    my ($n) = @_;
    my $binary = sprintf '%b', $n + 1;
    return ('0' x (length($binary) - 1)) . $binary;
}

sub se {
    my ($n) = @_;
    return ue($n > 0 ? 2 * $n - 1 : -2 * $n);
}

sub packed {
    my ($bits) = @_;
    $bits .= '0' x (-length($bits) % 8);
    return pack 'B*', $bits;
}

# After two bytes of 0, a byte of 0 to 3 has a byte of 3 before it.
sub guarded {
    my ($bytes) = @_;
    my ($out, $zeros) = ('', 0);
    for my $byte (unpack 'C*', $bytes) {
        if ($zeros >= 2 && $byte <= 3) {
            $out .= chr 3;
            $zeros = 0;
        }
        $zeros = $byte ? 0 : $zeros + 1;
        $out .= chr $byte;
    }
    return $out;
}

sub unguarded {
    my ($bytes) = @_;
    $bytes =~ s/\0\0\x03/\0\0/g;
    return $bytes;
}

# A reader of bits.
sub bits_of { my ($nal) = @_; return { bits => unpack('B*', unguarded(substr $nal, 1)), at => 0 } }
sub u  { my ($r, $n) = @_; my $v = substr $r->{bits}, $r->{at}, $n; $r->{at} += $n; return oct "0b$v" }
sub rue {
    my ($r) = @_;
    my $zeros = 0;
    $zeros++ while substr($r->{bits}, $r->{at} + $zeros, 1) eq '0';
    $r->{at} += $zeros + 1;
    return (1 << $zeros) - 1 + ($zeros ? u($r, $zeros) : 0);
}
sub rse { my ($r) = @_; my $k = rue($r); return $k & 1 ? ($k + 1) / 2 : -$k / 2 }

# 7.3.2.1.1 and E.1.1, for a profile that has no chroma_format_idc.
sub sps {
    my ($nal) = @_;
    my $r = bits_of($nal);
    my %f = (nal_ref_idc => (ord($nal) >> 5) & 3, nal_unit_type => ord($nal) & 31);
    $f{profile_idc} = u($r, 8);
    $f{"constraint_set${_}_flag"} = u($r, 1) for 0 .. 5;
    $f{reserved_zero_2bits} = u($r, 2);
    $f{level_idc} = u($r, 8);
    $f{seq_parameter_set_id} = rue($r);
    $f{log2_max_frame_num_minus4} = rue($r);
    $f{pic_order_cnt_type} = rue($r);
    die 'a pic_order_cnt_type this reader was not written for' if $f{pic_order_cnt_type} != 2;
    $f{max_num_ref_frames} = rue($r);
    $f{gaps_in_frame_num_value_allowed_flag} = u($r, 1);
    $f{pic_width_in_mbs_minus1} = rue($r);
    $f{pic_height_in_map_units_minus1} = rue($r);
    $f{frame_mbs_only_flag} = u($r, 1);
    $f{mb_adaptive_frame_field_flag} = u($r, 1) unless $f{frame_mbs_only_flag};
    $f{direct_8x8_inference_flag} = u($r, 1);
    $f{frame_cropping_flag} = u($r, 1);
    if ($f{frame_cropping_flag}) {
        $f{"frame_crop_${_}_offset"} = rue($r) for qw(left right top bottom);
    }
    $f{vui_parameters_present_flag} = u($r, 1);
    if ($f{vui_parameters_present_flag}) {
        $f{aspect_ratio_info_present_flag} = u($r, 1);
        $f{aspect_ratio_idc} = u($r, 8) if $f{aspect_ratio_info_present_flag};
        $f{overscan_info_present_flag} = u($r, 1);
        $f{video_signal_type_present_flag} = u($r, 1);
        if ($f{video_signal_type_present_flag}) {
            $f{video_format} = u($r, 3);
            $f{video_full_range_flag} = u($r, 1);
            $f{colour_description_present_flag} = u($r, 1);
            if ($f{colour_description_present_flag}) {
                $f{$_} = u($r, 8) for qw(colour_primaries transfer_characteristics matrix_coefficients);
            }
        }
        $f{chroma_loc_info_present_flag} = u($r, 1);
        if ($f{chroma_loc_info_present_flag}) {
            $f{$_} = rue($r) for qw(chroma_sample_loc_type_top_field chroma_sample_loc_type_bottom_field);
        }
        $f{timing_info_present_flag} = u($r, 1);
        if ($f{timing_info_present_flag}) {
            $f{num_units_in_tick} = u($r, 32);
            $f{time_scale} = u($r, 32);
            $f{fixed_frame_rate_flag} = u($r, 1);
        }
        $f{nal_hrd_parameters_present_flag} = u($r, 1);
        $f{vcl_hrd_parameters_present_flag} = u($r, 1);
        $f{pic_struct_present_flag} = u($r, 1);
        $f{bitstream_restriction_flag} = u($r, 1);
        if ($f{bitstream_restriction_flag}) {
            $f{motion_vectors_over_pic_boundaries_flag} = u($r, 1);
            $f{$_} = rue($r) for qw(max_bytes_per_pic_denom max_bits_per_mb_denom log2_max_mv_length_horizontal
                                     log2_max_mv_length_vertical max_num_reorder_frames max_dec_frame_buffering);
        }
    }
    $f{trailing} = substr $r->{bits}, $r->{at};
    return \%f;
}

# 7.3.2.2, as far as a baseline stream goes.
sub pps {
    my ($nal) = @_;
    my $r = bits_of($nal);
    my %f = (nal_ref_idc => (ord($nal) >> 5) & 3, nal_unit_type => ord($nal) & 31);
    $f{pic_parameter_set_id} = rue($r);
    $f{seq_parameter_set_id} = rue($r);
    $f{entropy_coding_mode_flag} = u($r, 1);
    $f{bottom_field_pic_order_in_frame_present_flag} = u($r, 1);
    $f{num_slice_groups_minus1} = rue($r);
    $f{num_ref_idx_l0_default_active_minus1} = rue($r);
    $f{num_ref_idx_l1_default_active_minus1} = rue($r);
    $f{weighted_pred_flag} = u($r, 1);
    $f{weighted_bipred_idc} = u($r, 2);
    $f{pic_init_qp_minus26} = rse($r);
    $f{pic_init_qs_minus26} = rse($r);
    $f{chroma_qp_index_offset} = rse($r);
    $f{deblocking_filter_control_present_flag} = u($r, 1);
    $f{constrained_intra_pred_flag} = u($r, 1);
    $f{redundant_pic_cnt_present_flag} = u($r, 1);
    $f{trailing} = substr $r->{bits}, $r->{at};
    return \%f;
}

# 7.3.3, for an IDR picture of the streams the two readers above read.
sub slice_head {
    my ($nal, $sps, $pps) = @_;
    my $r = bits_of($nal);
    my %f = (nal_ref_idc => (ord($nal) >> 5) & 3, nal_unit_type => ord($nal) & 31);
    $f{first_mb_in_slice} = rue($r);
    $f{slice_type} = rue($r);
    $f{pic_parameter_set_id} = rue($r);
    $f{frame_num} = u($r, $sps->{log2_max_frame_num_minus4} + 4);
    $f{idr_pic_id} = rue($r) if $f{nal_unit_type} == 5;
    if ($f{nal_ref_idc}) {
        $f{no_output_of_prior_pics_flag} = u($r, 1);
        $f{long_term_reference_flag} = u($r, 1);
    }
    $f{slice_qp_delta} = rse($r);
    if ($pps->{deblocking_filter_control_present_flag}) {
        $f{disable_deblocking_filter_idc} = rue($r);
        if ($f{disable_deblocking_filter_idc} != 1) {
            $f{slice_alpha_c0_offset_div2} = rse($r);
            $f{slice_beta_offset_div2} = rse($r);
        }
    }
    $f{first_mb_type} = rue($r);
    return \%f;
}

# A stream with start codes, as its units.
sub units { my ($stream) = @_; my @u = split /\0\0\0\x01/, $stream; shift @u; return @u }

# The unit of a frame's data, by the contract: a byte of head, a byte of 5,
# the size as bytes of 255 and what is left, the id, the data and a byte of
# 0x80, with everything after the head guarded.
sub sei {
    my ($id, $data) = @_;
    my $size = 16 + length $data;
    my $coded = ("\xFF" x int($size / 255)) . chr($size % 255);
    return "\x06" . guarded("\x05" . $coded . $id . $data . "\x80");
}

# The id a frame's data lies behind where none is given.
sub own_id { require Digest::MD5; return Digest::MD5::md5('Video::Frames frame data 1') }

1;
