#include "vidfrm/stream.h"

int vidfrm_slice_begin(vidfrm_bits *bits, vidfrm_bytes *out, uint32_t number, int filter)
{
    int code;

    code = vidfrm_nal_begin(bits, out, VIDFRM_NAL_IDR);
    code |= vidfrm_put_ue(bits, 0);             /* first_mb_in_slice */
    code |= vidfrm_put_ue(bits, 7);             /* slice_type: I, and every slice of the picture is */
    code |= vidfrm_put_ue(bits, 0);             /* pic_parameter_set_id */
    code |= vidfrm_bits_put(bits, 0, 4);        /* frame_num */
    code |= vidfrm_put_ue(bits, number & 1);    /* idr_pic_id: two in a row differ */
    code |= vidfrm_bits_put(bits, 0, 1);        /* no_output_of_prior_pics_flag */
    code |= vidfrm_bits_put(bits, 0, 1);        /* long_term_reference_flag */
    code |= vidfrm_put_se(bits, 0);             /* slice_qp_delta */
    if (filter) {
        code |= vidfrm_put_ue(bits, 0);         /* disable_deblocking_filter_idc */
        code |= vidfrm_put_se(bits, 0);         /* slice_alpha_c0_offset_div2 */
        code |= vidfrm_put_se(bits, 0);         /* slice_beta_offset_div2 */
    } else {
        code |= vidfrm_put_ue(bits, 1);
    }
    return code == VIDFRM_OK ? VIDFRM_OK : VIDFRM_E_MEMORY;
}

int vidfrm_slice_plain(vidfrm_bits *bits, const vidfrm_planes *coded, uint32_t across, uint32_t down)
{
    const uint8_t *luma = coded->y + (size_t)down * 16 * coded->width + (size_t)across * 16;
    size_t wide = coded->width / 2, at = (size_t)down * 8 * wide + (size_t)across * 8;
    unsigned row;
    int code;

    code = vidfrm_put_ue(bits, 25);             /* mb_type: I_PCM */
    code |= vidfrm_bits_whole(bits);            /* pcm_alignment_zero_bit */
    for (row = 0; row < 16; row++)
        code |= vidfrm_bits_bytes(bits, luma + (size_t)row * coded->width, 16);
    for (row = 0; row < 8; row++)
        code |= vidfrm_bits_bytes(bits, coded->cb + at + row * wide, 8);
    for (row = 0; row < 8; row++)
        code |= vidfrm_bits_bytes(bits, coded->cr + at + row * wide, 8);
    return code == VIDFRM_OK ? VIDFRM_OK : VIDFRM_E_MEMORY;
}

int vidfrm_slice_end(vidfrm_bits *bits)
{
    return vidfrm_nal_end(bits) == VIDFRM_OK ? VIDFRM_OK : VIDFRM_E_MEMORY;
}

