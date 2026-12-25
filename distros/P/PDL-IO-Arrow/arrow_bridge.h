#ifndef PDL_IO_ARROW_BRIDGE_H
#define PDL_IO_ARROW_BRIDGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    char*    name;
    char*    type_name; /* double, float, sbyte, byte, short, ushort, long, ulong, longlong, ulonglong, cfloat, cdouble, utf8 */
    uint8_t* data;
    size_t   data_len;
    int64_t  num_elements;
    uint8_t* valid_bitmap; /* NULL when all elements are valid; otherwise 1 byte/elem (1=valid, 0=null) */
    char**   strings;      /* for type_name == "utf8": num_elements pointers (NULL = null) */
    size_t*  string_lens;  /* for type_name == "utf8": byte lengths */
} PdlArrowColumn;

typedef struct {
    PdlArrowColumn* columns;
    size_t          num_columns;
    char*           error;
} PdlArrowTable;

typedef struct PdlArrowStream PdlArrowStream;

void pdl_arrow_table_free(PdlArrowTable* table);
void pdl_arrow_string_free(char* s);

/* format: 0 = Arrow IPC file, 1 = Parquet */
PdlArrowTable* pdl_arrow_read_file(const char* path, int format);
PdlArrowTable* pdl_arrow_read_file_ex(const char* path, int format,
                                      const char* const* proj_cols, size_t num_proj_cols);

/* format: 0 = Arrow IPC file, 1 = Parquet; returns NULL on success or malloc'd error string */
char* pdl_arrow_write_file(const char* path, int format,
                           const PdlArrowColumn* cols, size_t num_cols);

/* In-memory Arrow IPC stream reader/writer (for Spark Connect / pipe IPC) */
PdlArrowTable* pdl_arrow_read_ipc_stream_buffer(const uint8_t* buf, size_t len);
char* pdl_arrow_write_ipc_stream_buffer(const PdlArrowColumn* cols, size_t num_cols,
                                        uint8_t** out_buf, size_t* out_len);
void pdl_arrow_buffer_free(uint8_t* buf);

/* Streaming RecordBatch reader (format: 0 = Arrow IPC, 1 = Parquet) */
PdlArrowStream* pdl_arrow_stream_open(const char* path, int format,
                                      const char* const* proj_cols, size_t num_proj_cols,
                                      int64_t batch_size, char** err_out);

/* Returns next batch as PdlArrowTable*, or NULL at EOF (check *err_out for error). */
PdlArrowTable* pdl_arrow_stream_next(PdlArrowStream* stream, char** err_out);

/* Exports an Arrow C Data Interface ArrowArrayStream* (heap-allocated). */
void* pdl_arrow_stream_export_c_stream(PdlArrowStream* stream, char** err_out);
void  pdl_arrow_c_stream_free(void* c_stream_ptr);

void pdl_arrow_stream_close(PdlArrowStream* stream);

#ifdef __cplusplus
}
#endif

#endif /* PDL_IO_ARROW_BRIDGE_H */
