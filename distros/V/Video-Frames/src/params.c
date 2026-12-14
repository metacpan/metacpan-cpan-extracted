#include "vidfrm/stream.h"

int vidfrm_how_settled(vidfrm_how *how)
{
    if (!how)
        return VIDFRM_E_ARGUMENT;
    if (!how->rate_upper && !how->rate_lower)
        how->rate_upper = VIDFRM_RATE_DEFAULT;
    if (!how->rate_lower)
        how->rate_lower = 1;
    if (!how->quality)
        how->quality = VIDFRM_QUALITY_DEFAULT;
    if (!how->coding)
        how->coding = VIDFRM_CODING;
    /* The stream writes twice the rate's upper number in 32 bits, and the
     * file writes the frames times its lower number in 32. */
    if (!vidfrm_size_allowed(how->width, how->height)
        || !how->rate_upper || how->rate_upper > 0x7FFFFFFFu
        || !how->frames || (uint64_t)how->frames * how->rate_lower > 0xFFFFFFFFu
        || how->quality > 100
        || how->coding != VIDFRM_CODING
        || how->frame_data > VIDFRM_FRAME_DATA_MOST)
        return VIDFRM_E_ARGUMENT;
    return VIDFRM_OK;
}

/* Many fields, each of which can only fail by the room running out, and a
 * writer that has refused one put refuses the rest. So the answers are
 * gathered and looked at once. */
#define PUT(value, count) (code |= vidfrm_bits_put(&bits, (value), (count)))
#define UE(value)         (code |= vidfrm_put_ue(&bits, (value)))
#define SE(value)         (code |= vidfrm_put_se(&bits, (value)))

int vidfrm_sps_write(vidfrm_bytes *out, const vidfrm_how *how, unsigned level)
{
    vidfrm_bits bits;
    uint32_t across = VIDFRM_SIDE_CODED(how->width) / 16, down = VIDFRM_SIDE_CODED(how->height) / 16;
    uint32_t right = (across * 16 - how->width) / 2, below = (down * 16 - how->height) / 2;
    int code;

    code = vidfrm_nal_begin(&bits, out, VIDFRM_NAL_SPS);
    PUT(66, 8);             /* profile_idc: baseline */
    PUT(0xC0, 8);           /* constraint_set0_flag and constraint_set1_flag */
    PUT(level, 8);          /* level_idc */
    UE(0);                  /* seq_parameter_set_id */
    UE(0);                  /* log2_max_frame_num_minus4 */
    UE(2);                  /* pic_order_cnt_type */
    UE(0);                  /* max_num_ref_frames */
    PUT(0, 1);              /* gaps_in_frame_num_value_allowed_flag */
    UE(across - 1);         /* pic_width_in_mbs_minus1 */
    UE(down - 1);           /* pic_height_in_map_units_minus1 */
    PUT(1, 1);              /* frame_mbs_only_flag */
    PUT(1, 1);              /* direct_8x8_inference_flag */
    if (right || below) {
        PUT(1, 1);          /* frame_cropping_flag */
        UE(0);
        UE(right);
        UE(0);
        UE(below);
    } else {
        PUT(0, 1);
    }
    PUT(1, 1);              /* vui_parameters_present_flag */
    PUT(1, 1);              /* aspect_ratio_info_present_flag */
    PUT(1, 8);              /* aspect_ratio_idc: square */
    PUT(0, 1);              /* overscan_info_present_flag */
    PUT(1, 1);              /* video_signal_type_present_flag */
    PUT(5, 3);              /* video_format: unspecified */
    PUT(0, 1);              /* video_full_range_flag */
    PUT(1, 1);              /* colour_description_present_flag */
    PUT(1, 8);              /* colour_primaries: BT.709 */
    PUT(1, 8);              /* transfer_characteristics */
    PUT(1, 8);              /* matrix_coefficients */
    PUT(1, 1);              /* chroma_loc_info_present_flag */
    UE(1);                  /* chroma_sample_loc_type_top_field: the middle */
    UE(1);                  /* chroma_sample_loc_type_bottom_field */
    PUT(1, 1);              /* timing_info_present_flag */
    PUT(how->rate_lower, 32);       /* num_units_in_tick */
    PUT(how->rate_upper * 2, 32);   /* time_scale */
    PUT(1, 1);              /* fixed_frame_rate_flag */
    PUT(0, 1);              /* nal_hrd_parameters_present_flag */
    PUT(0, 1);              /* vcl_hrd_parameters_present_flag */
    PUT(0, 1);              /* pic_struct_present_flag */
    PUT(1, 1);              /* bitstream_restriction_flag */
    PUT(1, 1);              /* motion_vectors_over_pic_boundaries_flag */
    UE(0);                  /* max_bytes_per_pic_denom: no limit */
    UE(1);                  /* max_bits_per_mb_denom: 3,200 bits */
    UE(16);                 /* log2_max_mv_length_horizontal */
    UE(16);                 /* log2_max_mv_length_vertical */
    UE(0);                  /* max_num_reorder_frames */
    UE(0);                  /* max_dec_frame_buffering */
    code |= vidfrm_nal_end(&bits);
    return code == VIDFRM_OK ? VIDFRM_OK : VIDFRM_E_MEMORY;
}

int vidfrm_pps_write(vidfrm_bytes *out, const vidfrm_how *how)
{
    vidfrm_bits bits;
    int code, qp = vidfrm_qp_of_quality(how->quality);

    if (qp < 0)
        return VIDFRM_E_ARGUMENT;
    code = vidfrm_nal_begin(&bits, out, VIDFRM_NAL_PPS);
    UE(0);                  /* pic_parameter_set_id */
    UE(0);                  /* seq_parameter_set_id */
    PUT(0, 1);              /* entropy_coding_mode_flag: CAVLC */
    PUT(0, 1);              /* bottom_field_pic_order_in_frame_present_flag */
    UE(0);                  /* num_slice_groups_minus1 */
    UE(0);                  /* num_ref_idx_l0_default_active_minus1 */
    UE(0);                  /* num_ref_idx_l1_default_active_minus1 */
    PUT(0, 1);              /* weighted_pred_flag */
    PUT(0, 2);              /* weighted_bipred_idc */
    SE(qp - 26);            /* pic_init_qp_minus26 */
    SE(0);                  /* pic_init_qs_minus26 */
    SE(0);                  /* chroma_qp_index_offset */
    PUT(1, 1);              /* deblocking_filter_control_present_flag */
    PUT(0, 1);              /* constrained_intra_pred_flag */
    PUT(0, 1);              /* redundant_pic_cnt_present_flag */
    code |= vidfrm_nal_end(&bits);
    return code == VIDFRM_OK ? VIDFRM_OK : VIDFRM_E_MEMORY;
}
