#include "arrow_bridge.h"

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <numeric>
#include <string>
#include <vector>

#include <arrow/api.h>
#include <arrow/c/abi.h>
#include <arrow/c/bridge.h>
#include <arrow/io/api.h>
#include <arrow/ipc/api.h>
#include <parquet/arrow/reader.h>
#include <parquet/arrow/writer.h>

static char* dup_str(const std::string& s) {
    char* out = static_cast<char*>(std::malloc(s.size() + 1));
    if (out) {
        std::memcpy(out, s.data(), s.size());
        out[s.size()] = '\0';
    }
    return out;
}

static char* dup_bytes(const char* p, size_t n) {
    char* out = static_cast<char*>(std::malloc(n + 1));
    if (out) {
        if (n > 0) std::memcpy(out, p, n);
        out[n] = '\0';
    }
    return out;
}

void pdl_arrow_string_free(char* s) {
    std::free(s);
}

void pdl_arrow_table_free(PdlArrowTable* table) {
    if (!table) return;
    for (size_t i = 0; i < table->num_columns; ++i) {
        std::free(table->columns[i].name);
        std::free(table->columns[i].type_name);
        std::free(table->columns[i].data);
        std::free(table->columns[i].valid_bitmap);
        if (table->columns[i].strings) {
            for (int64_t j = 0; j < table->columns[i].num_elements; ++j) {
                std::free(table->columns[i].strings[j]);
            }
            std::free(table->columns[i].strings);
        }
        std::free(table->columns[i].string_lens);
    }
    std::free(table->columns);
    std::free(table->error);
    std::free(table);
}

static uint8_t* build_valid_bitmap(const std::shared_ptr<arrow::ChunkedArray>& col) {
    if (col->null_count() == 0) return nullptr;
    int64_t total_len = col->length();
    uint8_t* bm = static_cast<uint8_t*>(std::malloc(total_len > 0 ? static_cast<size_t>(total_len) : 1));
    if (!bm) return nullptr;
    int64_t pos = 0;
    for (int c = 0; c < col->num_chunks(); ++c) {
        auto chunk = col->chunk(c);
        int64_t n  = chunk->length();
        for (int64_t i = 0; i < n; ++i) {
            bm[pos++] = chunk->IsNull(i) ? 0 : 1;
        }
    }
    return bm;
}

static bool extract_string_column(const std::shared_ptr<arrow::ChunkedArray>& col,
                                  const std::string& name,
                                  PdlArrowColumn* out,
                                  std::string* err) {
    int64_t total_len = col->length();
    if (total_len < 0) {
        *err = "Negative length in string column '" + name + "'";
        return false;
    }
    size_t alloc_n = total_len > 0 ? static_cast<size_t>(total_len) : 1;
    char**  strs = static_cast<char**>(std::calloc(alloc_n, sizeof(char*)));
    size_t* lens = static_cast<size_t*>(std::calloc(alloc_n, sizeof(size_t)));
    if (!strs || !lens) {
        std::free(strs);
        std::free(lens);
        *err = "Out of memory allocating string arrays for column '" + name + "'";
        return false;
    }

    int64_t pos = 0;
    auto type_id = col->type()->id();
    for (int c = 0; c < col->num_chunks(); ++c) {
        auto chunk = col->chunk(c);
        int64_t n  = chunk->length();
        if (type_id == arrow::Type::STRING) {
            auto arr = std::static_pointer_cast<arrow::StringArray>(chunk);
            for (int64_t i = 0; i < n; ++i, ++pos) {
                if (arr->IsNull(i)) {
                    strs[pos] = nullptr;
                    lens[pos] = 0;
                } else {
                    auto view = arr->GetView(i);
                    strs[pos] = dup_bytes(view.data(), view.size());
                    lens[pos] = view.size();
                }
            }
        } else {
            auto arr = std::static_pointer_cast<arrow::LargeStringArray>(chunk);
            for (int64_t i = 0; i < n; ++i, ++pos) {
                if (arr->IsNull(i)) {
                    strs[pos] = nullptr;
                    lens[pos] = 0;
                } else {
                    auto view = arr->GetView(i);
                    strs[pos] = dup_bytes(view.data(), view.size());
                    lens[pos] = view.size();
                }
            }
        }
    }

    out->name         = dup_str(name);
    out->type_name    = dup_str("utf8");
    out->data         = nullptr;
    out->data_len     = 0;
    out->num_elements = total_len;
    out->valid_bitmap = nullptr;
    out->strings      = strs;
    out->string_lens  = lens;
    return true;
}

static bool extract_bool_column(const std::shared_ptr<arrow::ChunkedArray>& col,
                                const std::string& name,
                                PdlArrowColumn* out,
                                std::string* err) {
    int64_t total_len = col->length();
    uint8_t* buf = static_cast<uint8_t*>(std::calloc(total_len > 0 ? static_cast<size_t>(total_len) : 1, 1));
    if (!buf) {
        *err = "Out of memory allocating bool buffer for column '" + name + "'";
        return false;
    }
    int64_t pos = 0;
    for (int c = 0; c < col->num_chunks(); ++c) {
        auto arr = std::static_pointer_cast<arrow::BooleanArray>(col->chunk(c));
        for (int64_t i = 0; i < arr->length(); ++i, ++pos) {
            buf[pos] = (arr->IsValid(i) && arr->Value(i)) ? 1 : 0;
        }
    }
    out->name         = dup_str(name);
    out->type_name    = dup_str("byte");
    out->data         = buf;
    out->data_len     = static_cast<size_t>(total_len);
    out->num_elements = total_len;
    out->valid_bitmap = build_valid_bitmap(col);
    out->strings      = nullptr;
    out->string_lens  = nullptr;
    return true;
}

static bool extract_column(const std::shared_ptr<arrow::ChunkedArray>& col,
                           const std::string& name,
                           PdlArrowColumn* out,
                           std::string* err) {
    auto type_id = col->type()->id();
    const char* pdl_type = nullptr;
    size_t elem_size = 0;

    if (type_id == arrow::Type::STRING || type_id == arrow::Type::LARGE_STRING) {
        return extract_string_column(col, name, out, err);
    }
    if (type_id == arrow::Type::BOOL) {
        return extract_bool_column(col, name, out, err);
    }

    if (type_id == arrow::Type::FIXED_SIZE_LIST) {
        auto fsl_type = std::static_pointer_cast<arrow::FixedSizeListType>(col->type());
        auto val_id   = fsl_type->value_type()->id();
        if (fsl_type->list_size() == 2 && (val_id == arrow::Type::FLOAT || val_id == arrow::Type::DOUBLE)) {
            if (col->null_count() > 0) {
                *err = "NULL values are not supported in complex column '" + name + "'";
                return false;
            }
            pdl_type  = (val_id == arrow::Type::FLOAT) ? "cfloat" : "cdouble";
            elem_size = (val_id == arrow::Type::FLOAT) ? 8 : 16;
            int64_t total_len = col->length();
            if (total_len < 0 || static_cast<uint64_t>(total_len) > SIZE_MAX / elem_size) {
                *err = "Integer overflow computing buffer size for column '" + name + "'";
                return false;
            }
            size_t total_bytes = static_cast<size_t>(total_len) * elem_size;
            uint8_t* buf = static_cast<uint8_t*>(std::malloc(total_bytes > 0 ? total_bytes : 1));
            if (!buf) {
                *err = "Out of memory allocating complex buffer for column '" + name + "'";
                return false;
            }
            size_t offset_bytes = 0;
            for (int c = 0; c < col->num_chunks(); ++c) {
                auto fsl_arr = std::static_pointer_cast<arrow::FixedSizeListArray>(col->chunk(c));
                int64_t n = fsl_arr->length();
                if (n == 0) continue;
                auto values = fsl_arr->values();
                if (!values || values->null_count() > 0) {
                    std::free(buf);
                    *err = "NULL values are not supported in complex child array for column '" + name + "'";
                    return false;
                }
                const auto& vdata = values->data();
                if (!vdata || vdata->buffers.size() <= 1 || vdata->buffers[1] == nullptr) {
                    std::free(buf);
                    *err = "Missing data buffer in complex column '" + name + "'";
                    return false;
                }
                size_t child_elem = elem_size / 2;
                int64_t start_idx = vdata->offset + fsl_arr->offset() * 2;
                size_t nbytes = static_cast<size_t>(n) * elem_size;
                if (start_idx < 0 || static_cast<size_t>(start_idx) * child_elem + nbytes > static_cast<size_t>(vdata->buffers[1]->size())) {
                    std::free(buf);
                    *err = "Buffer bounds exceeded in complex column '" + name + "'";
                    return false;
                }
                const uint8_t* raw = vdata->buffers[1]->data() + (static_cast<size_t>(start_idx) * child_elem);
                std::memcpy(buf + offset_bytes, raw, nbytes);
                offset_bytes += nbytes;
            }
            out->name         = dup_str(name);
            out->type_name    = dup_str(pdl_type);
            out->data         = buf;
            out->data_len     = total_bytes;
            out->num_elements = total_len;
            out->valid_bitmap = nullptr;
            out->strings      = nullptr;
            out->string_lens  = nullptr;
            return true;
        }
    }

    if (type_id == arrow::Type::LIST) {
        auto list_type = std::static_pointer_cast<arrow::ListType>(col->type());
        auto val_id    = list_type->value_type()->id();
        if (val_id == arrow::Type::FLOAT || val_id == arrow::Type::DOUBLE) {
            if (col->null_count() > 0) {
                *err = "NULL values are not supported in complex list column '" + name + "'";
                return false;
            }
            pdl_type  = (val_id == arrow::Type::FLOAT) ? "cfloat" : "cdouble";
            elem_size = (val_id == arrow::Type::FLOAT) ? 8 : 16;
            int64_t total_len = col->length();
            if (total_len < 0 || static_cast<uint64_t>(total_len) > SIZE_MAX / elem_size) {
                *err = "Integer overflow computing buffer size for column '" + name + "'";
                return false;
            }
            size_t total_bytes = static_cast<size_t>(total_len) * elem_size;
            uint8_t* buf = static_cast<uint8_t*>(std::malloc(total_bytes > 0 ? total_bytes : 1));
            if (!buf) {
                *err = "Out of memory allocating complex list buffer for column '" + name + "'";
                return false;
            }
            size_t offset_bytes = 0;
            for (int c = 0; c < col->num_chunks(); ++c) {
                auto list_arr = std::static_pointer_cast<arrow::ListArray>(col->chunk(c));
                int64_t n = list_arr->length();
                if (n == 0) continue;
                auto values = list_arr->values();
                if (!values || values->null_count() > 0) {
                    std::free(buf);
                    *err = "NULL values are not supported in complex list values for column '" + name + "'";
                    return false;
                }
                const auto& vdata = values->data();
                if (!vdata || vdata->buffers.size() <= 1 || vdata->buffers[1] == nullptr) {
                    std::free(buf);
                    *err = "Missing data buffer in complex list column '" + name + "'";
                    return false;
                }
                size_t child_elem = elem_size / 2;
                size_t buf_size = static_cast<size_t>(vdata->buffers[1]->size());
                const uint8_t* base = vdata->buffers[1]->data();
                for (int64_t i = 0; i < n; ++i) {
                    if (list_arr->value_length(i) != 2) {
                        std::free(buf);
                        *err = "Variable-length list element != 2 in complex column '" + name + "'";
                        return false;
                    }
                    int64_t start_idx = vdata->offset + list_arr->value_offset(i);
                    if (start_idx < 0 || static_cast<size_t>(start_idx) * child_elem + elem_size > buf_size) {
                        std::free(buf);
                        *err = "Buffer bounds exceeded in complex list column '" + name + "'";
                        return false;
                    }
                    std::memcpy(buf + offset_bytes, base + static_cast<size_t>(start_idx) * child_elem, elem_size);
                    offset_bytes += elem_size;
                }
            }
            out->name         = dup_str(name);
            out->type_name    = dup_str(pdl_type);
            out->data         = buf;
            out->data_len     = total_bytes;
            out->num_elements = total_len;
            out->valid_bitmap = nullptr;
            out->strings      = nullptr;
            out->string_lens  = nullptr;
            return true;
        }
    }

    switch (type_id) {
        case arrow::Type::DOUBLE: pdl_type = "double";    elem_size = 8; break;
        case arrow::Type::FLOAT:  pdl_type = "float";     elem_size = 4; break;
        case arrow::Type::INT8:   pdl_type = "sbyte";     elem_size = 1; break;
        case arrow::Type::UINT8:  pdl_type = "byte";      elem_size = 1; break;
        case arrow::Type::INT16:  pdl_type = "short";     elem_size = 2; break;
        case arrow::Type::UINT16: pdl_type = "ushort";    elem_size = 2; break;
        case arrow::Type::INT32:  pdl_type = "long";      elem_size = 4; break;
        case arrow::Type::UINT32: pdl_type = "ulong";     elem_size = 4; break;
        case arrow::Type::INT64:  pdl_type = "longlong";  elem_size = 8; break;
        case arrow::Type::UINT64: pdl_type = "ulonglong"; elem_size = 8; break;
        default:
            *err = "Unsupported Arrow column type for '" + name + "': " + col->type()->ToString();
            return false;
    }

    int64_t total_len = col->length();
    if (total_len < 0 || static_cast<uint64_t>(total_len) > SIZE_MAX / elem_size) {
        *err = "Integer overflow computing buffer size for column '" + name + "'";
        return false;
    }
    size_t total_bytes = static_cast<size_t>(total_len) * elem_size;
    uint8_t* buf = static_cast<uint8_t*>(std::calloc(total_bytes > 0 ? total_bytes : 1, 1));
    if (!buf) {
        *err = "Out of memory allocating buffer for column '" + name + "'";
        return false;
    }

    size_t offset_bytes = 0;
    for (int c = 0; c < col->num_chunks(); ++c) {
        auto chunk = col->chunk(c);
        int64_t n = chunk->length();
        if (n == 0) continue;
        const auto& data = chunk->data();
        if (!data || data->buffers.size() <= 1 || data->buffers[1] == nullptr) {
            std::free(buf);
            *err = "Missing data buffer in numeric column '" + name + "'";
            return false;
        }
        size_t nbytes = static_cast<size_t>(n) * elem_size;
        if (data->offset < 0 || static_cast<size_t>(data->offset) * elem_size + nbytes > static_cast<size_t>(data->buffers[1]->size())) {
            std::free(buf);
            *err = "Buffer bounds exceeded in numeric column '" + name + "'";
            return false;
        }
        const uint8_t* raw = data->buffers[1]->data() + (static_cast<size_t>(data->offset) * elem_size);
        std::memcpy(buf + offset_bytes, raw, nbytes);
        offset_bytes += nbytes;
    }

    out->name         = dup_str(name);
    out->type_name    = dup_str(pdl_type);
    out->data         = buf;
    out->data_len     = total_bytes;
    out->num_elements = total_len;
    out->valid_bitmap = build_valid_bitmap(col);
    out->strings      = nullptr;
    out->string_lens  = nullptr;
    return true;
}

static PdlArrowTable* table_to_pdl_arrow(const std::shared_ptr<arrow::Table>& table) {
    PdlArrowTable* res = static_cast<PdlArrowTable*>(std::calloc(1, sizeof(PdlArrowTable)));
    if (!res) return nullptr;
    int ncols = table->num_columns();
    res->columns = static_cast<PdlArrowColumn*>(std::calloc(ncols > 0 ? ncols : 1, sizeof(PdlArrowColumn)));
    res->num_columns = 0;
    for (int i = 0; i < ncols; ++i) {
        std::string err;
        if (!extract_column(table->column(i), table->schema()->field(i)->name(),
                            &res->columns[res->num_columns], &err)) {
            res->error = dup_str(err);
            return res;
        }
        res->num_columns++;
    }
    return res;
}

static PdlArrowTable* batch_to_pdl_arrow(const std::shared_ptr<arrow::RecordBatch>& batch) {
    auto tbl_res = arrow::Table::FromRecordBatches(batch->schema(), { batch });
    if (!tbl_res.ok()) {
        PdlArrowTable* res = static_cast<PdlArrowTable*>(std::calloc(1, sizeof(PdlArrowTable)));
        if (res) res->error = dup_str("FromRecordBatches failed: " + tbl_res.status().ToString());
        return res;
    }
    return table_to_pdl_arrow(*tbl_res);
}

static bool resolve_col_indices(const std::shared_ptr<arrow::Schema>& schema,
                                const char* const* proj_cols,
                                size_t num_proj_cols,
                                std::vector<int>* out_indices,
                                std::string* err) {
    out_indices->clear();
    if (!proj_cols || num_proj_cols == 0) {
        out_indices->resize(schema->num_fields());
        std::iota(out_indices->begin(), out_indices->end(), 0);
        return true;
    }
    for (size_t i = 0; i < num_proj_cols; ++i) {
        int idx = schema->GetFieldIndex(proj_cols[i]);
        if (idx < 0) {
            *err = std::string("Column not found in schema: ") + proj_cols[i];
            return false;
        }
        out_indices->push_back(idx);
    }
    return true;
}

PdlArrowTable* pdl_arrow_read_file_ex(const char* path, int format,
                                      const char* const* proj_cols, size_t num_proj_cols) {
    PdlArrowTable* res = static_cast<PdlArrowTable*>(std::calloc(1, sizeof(PdlArrowTable)));
    if (!res) return nullptr;

    auto infile_res = arrow::io::ReadableFile::Open(path);
    if (!infile_res.ok()) {
        res->error = dup_str("Failed to open file: " + infile_res.status().ToString());
        return res;
    }
    auto infile = *infile_res;

    std::shared_ptr<arrow::Table> table;
    if (format == 0) {
        auto reader_res = arrow::ipc::RecordBatchFileReader::Open(infile);
        if (!reader_res.ok()) {
            res->error = dup_str("Arrow IPC open failed: " + reader_res.status().ToString());
            return res;
        }
        auto reader = *reader_res;
        std::vector<int> col_idx;
        std::string perr;
        if (!resolve_col_indices(reader->schema(), proj_cols, num_proj_cols, &col_idx, &perr)) {
            res->error = dup_str(perr);
            return res;
        }
        std::vector<std::shared_ptr<arrow::RecordBatch>> batches;
        for (int i = 0; i < reader->num_record_batches(); ++i) {
            auto batch_res = reader->ReadRecordBatch(i);
            if (!batch_res.ok()) {
                res->error = dup_str("Arrow IPC read batch failed: " + batch_res.status().ToString());
                return res;
            }
            auto sel_res = (*batch_res)->SelectColumns(col_idx);
            if (!sel_res.ok()) {
                res->error = dup_str("Arrow IPC SelectColumns failed: " + sel_res.status().ToString());
                return res;
            }
            batches.push_back(*sel_res);
        }
        std::vector<std::shared_ptr<arrow::Field>> fields;
        for (int idx : col_idx) fields.push_back(reader->schema()->field(idx));
        auto tbl_res = arrow::Table::FromRecordBatches(arrow::schema(fields), batches);
        if (!tbl_res.ok()) {
            res->error = dup_str("Arrow Table::FromRecordBatches failed: " + tbl_res.status().ToString());
            return res;
        }
        table = *tbl_res;
    } else if (format == 1) {
        auto reader_res = parquet::arrow::OpenFile(infile, arrow::default_memory_pool());
        if (!reader_res.ok()) {
            res->error = dup_str("Parquet open failed: " + reader_res.status().ToString());
            return res;
        }
        auto& pq_reader = *reader_res;
        std::shared_ptr<arrow::Schema> schema;
        auto st_schema = pq_reader->GetSchema(&schema);
        if (!st_schema.ok()) {
            res->error = dup_str("Parquet GetSchema failed: " + st_schema.ToString());
            return res;
        }
        std::vector<int> col_idx;
        std::string perr;
        if (!resolve_col_indices(schema, proj_cols, num_proj_cols, &col_idx, &perr)) {
            res->error = dup_str(perr);
            return res;
        }
        auto status = pq_reader->ReadTable(col_idx, &table);
        if (!status.ok()) {
            res->error = dup_str("Parquet ReadTable failed: " + status.ToString());
            return res;
        }
    } else {
        res->error = dup_str("Unsupported format code");
        return res;
    }

    std::free(res);
    return table_to_pdl_arrow(table);
}

PdlArrowTable* pdl_arrow_read_file(const char* path, int format) {
    return pdl_arrow_read_file_ex(path, format, nullptr, 0);
}

/* Streaming RecordBatchReader adapter for Arrow IPC files with slicing + projection */
class IpcSliceReader : public arrow::RecordBatchReader {
public:
    IpcSliceReader(std::shared_ptr<arrow::ipc::RecordBatchFileReader> reader,
                   std::vector<int> col_indices,
                   std::shared_ptr<arrow::Schema> proj_schema,
                   int64_t batch_size)
        : reader_(std::move(reader)),
          col_indices_(std::move(col_indices)),
          schema_(std::move(proj_schema)),
          batch_size_(batch_size > 0 ? batch_size : 65536),
          next_rb_(0),
          cur_offset_(0) {}

    std::shared_ptr<arrow::Schema> schema() const override { return schema_; }

    arrow::Status ReadNext(std::shared_ptr<arrow::RecordBatch>* out) override {
        while (!cur_batch_ || cur_offset_ >= cur_batch_->num_rows()) {
            if (next_rb_ >= reader_->num_record_batches()) {
                *out = nullptr;
                return arrow::Status::OK();
            }
            ARROW_ASSIGN_OR_RAISE(auto raw, reader_->ReadRecordBatch(next_rb_++));
            ARROW_ASSIGN_OR_RAISE(cur_batch_, raw->SelectColumns(col_indices_));
            cur_offset_ = 0;
        }
        int64_t rem  = cur_batch_->num_rows() - cur_offset_;
        int64_t take = std::min(rem, batch_size_);
        *out = cur_batch_->Slice(cur_offset_, take);
        cur_offset_ += take;
        return arrow::Status::OK();
    }

private:
    std::shared_ptr<arrow::ipc::RecordBatchFileReader> reader_;
    std::vector<int>               col_indices_;
    std::shared_ptr<arrow::Schema> schema_;
    int64_t                        batch_size_;
    int                            next_rb_;
    std::shared_ptr<arrow::RecordBatch> cur_batch_;
    int64_t                        cur_offset_;
};

/* Wrapper RecordBatchReader that keeps Parquet FileReader & infile alive
 * for exported C Data Interface ArrowArrayStream consumers even after
 * pdl_arrow_stream_close() is called. Member declaration order ensures
 * inner_ is destroyed before pq_reader_ and infile_. */
class ParquetOwningReader : public arrow::RecordBatchReader {
public:
    ParquetOwningReader(std::shared_ptr<arrow::io::ReadableFile> infile,
                        std::shared_ptr<parquet::arrow::FileReader> pq_reader,
                        std::shared_ptr<arrow::RecordBatchReader> inner)
        : infile_(std::move(infile)),
          pq_reader_(std::move(pq_reader)),
          inner_(std::move(inner)) {}

    std::shared_ptr<arrow::Schema> schema() const override { return inner_->schema(); }

    arrow::Status ReadNext(std::shared_ptr<arrow::RecordBatch>* out) override {
        return inner_->ReadNext(out);
    }

private:
    std::shared_ptr<arrow::io::ReadableFile>    infile_;
    std::shared_ptr<parquet::arrow::FileReader> pq_reader_;
    std::shared_ptr<arrow::RecordBatchReader>   inner_;
};

struct PdlArrowStream {
    std::shared_ptr<arrow::io::ReadableFile>     infile;
    std::shared_ptr<parquet::arrow::FileReader>  pq_reader;
    std::shared_ptr<arrow::RecordBatchReader>    reader;
};

PdlArrowStream* pdl_arrow_stream_open(const char* path, int format,
                                      const char* const* proj_cols, size_t num_proj_cols,
                                      int64_t batch_size, char** err_out) {
    if (err_out) *err_out = nullptr;
    auto infile_res = arrow::io::ReadableFile::Open(path);
    if (!infile_res.ok()) {
        if (err_out) *err_out = dup_str("Failed to open file: " + infile_res.status().ToString());
        return nullptr;
    }

    auto* st = new PdlArrowStream();
    st->infile = *infile_res;

    if (format == 0) {
        auto r_res = arrow::ipc::RecordBatchFileReader::Open(st->infile);
        if (!r_res.ok()) {
            if (err_out) *err_out = dup_str("Arrow IPC open failed: " + r_res.status().ToString());
            delete st;
            return nullptr;
        }
        auto ipc = *r_res;
        std::vector<int> col_idx;
        std::string perr;
        if (!resolve_col_indices(ipc->schema(), proj_cols, num_proj_cols, &col_idx, &perr)) {
            if (err_out) *err_out = dup_str(perr);
            delete st;
            return nullptr;
        }
        std::vector<std::shared_ptr<arrow::Field>> fields;
        for (int idx : col_idx) fields.push_back(ipc->schema()->field(idx));
        st->reader = std::make_shared<IpcSliceReader>(ipc, std::move(col_idx), arrow::schema(fields), batch_size);
        return st;
    } else if (format == 1) {
        parquet::ArrowReaderProperties props;
        if (batch_size > 0) props.set_batch_size(batch_size);
        parquet::arrow::FileReaderBuilder builder;
        auto open_st = builder.Open(st->infile);
        if (!open_st.ok()) {
            if (err_out) *err_out = dup_str("Parquet open failed: " + open_st.ToString());
            delete st;
            return nullptr;
        }
        builder.properties(props);
        auto build_res = builder.Build();
        if (!build_res.ok()) {
            if (err_out) *err_out = dup_str("Parquet FileReaderBuilder failed: " + build_res.status().ToString());
            delete st;
            return nullptr;
        }
        st->pq_reader = std::shared_ptr<parquet::arrow::FileReader>(std::move(*build_res));

        std::shared_ptr<arrow::Schema> schema;
        auto sc_st = st->pq_reader->GetSchema(&schema);
        if (!sc_st.ok()) {
            if (err_out) *err_out = dup_str("Parquet GetSchema failed: " + sc_st.ToString());
            delete st;
            return nullptr;
        }
        std::vector<int> col_idx;
        std::string perr;
        if (!resolve_col_indices(schema, proj_cols, num_proj_cols, &col_idx, &perr)) {
            if (err_out) *err_out = dup_str(perr);
            delete st;
            return nullptr;
        }
        std::vector<int> row_groups(st->pq_reader->num_row_groups());
        std::iota(row_groups.begin(), row_groups.end(), 0);
        auto rbr_res = st->pq_reader->GetRecordBatchReader(row_groups, col_idx);
        if (!rbr_res.ok()) {
            if (err_out) *err_out = dup_str("Parquet GetRecordBatchReader failed: " + rbr_res.status().ToString());
            delete st;
            return nullptr;
        }
        st->reader = std::make_shared<ParquetOwningReader>(st->infile, st->pq_reader, std::move(*rbr_res));
        return st;
    }

    if (err_out) *err_out = dup_str("Unsupported format code");
    delete st;
    return nullptr;
}

PdlArrowTable* pdl_arrow_stream_next(PdlArrowStream* stream, char** err_out) {
    if (err_out) *err_out = nullptr;
    if (!stream || !stream->reader) return nullptr;
    std::shared_ptr<arrow::RecordBatch> batch;
    auto st = stream->reader->ReadNext(&batch);
    if (!st.ok()) {
        if (err_out) *err_out = dup_str("Stream ReadNext failed: " + st.ToString());
        return nullptr;
    }
    if (!batch) return nullptr; /* EOF */
    return batch_to_pdl_arrow(batch);
}

void* pdl_arrow_stream_export_c_stream(PdlArrowStream* stream, char** err_out) {
    if (err_out) *err_out = nullptr;
    if (!stream || !stream->reader) {
        if (err_out) *err_out = dup_str("Null or closed Arrow stream");
        return nullptr;
    }
    struct ArrowArrayStream* c_stream = static_cast<struct ArrowArrayStream*>(
        std::calloc(1, sizeof(struct ArrowArrayStream)));
    if (!c_stream) {
        if (err_out) *err_out = dup_str("Out of memory allocating ArrowArrayStream");
        return nullptr;
    }
    auto st = arrow::ExportRecordBatchReader(stream->reader, c_stream);
    if (!st.ok()) {
        std::free(c_stream);
        if (err_out) *err_out = dup_str("ExportRecordBatchReader failed: " + st.ToString());
        return nullptr;
    }
    return static_cast<void*>(c_stream);
}

void pdl_arrow_c_stream_free(void* c_stream_ptr) {
    if (!c_stream_ptr) return;
    struct ArrowArrayStream* cs = static_cast<struct ArrowArrayStream*>(c_stream_ptr);
    if (cs->release) {
        cs->release(cs);
    }
    std::free(cs);
}

void pdl_arrow_stream_close(PdlArrowStream* stream) {
    delete stream;
}

template <typename ArrowType, typename CType>
static arrow::Result<std::shared_ptr<arrow::Array>> build_numeric_array(
    const uint8_t* data, int64_t n, const uint8_t* valid_bitmap) {
    arrow::NumericBuilder<ArrowType> builder;
    ARROW_RETURN_NOT_OK(builder.Reserve(n));
    const CType* typed = reinterpret_cast<const CType*>(data);
    if (valid_bitmap) {
        ARROW_RETURN_NOT_OK(builder.AppendValues(typed, n, valid_bitmap));
    } else {
        ARROW_RETURN_NOT_OK(builder.AppendValues(typed, n));
    }
    return builder.Finish();
}

static arrow::Result<std::shared_ptr<arrow::Array>> build_string_array(
    char* const* strings, const size_t* lens, int64_t n) {
    arrow::StringBuilder builder;
    ARROW_RETURN_NOT_OK(builder.Reserve(n));
    for (int64_t i = 0; i < n; ++i) {
        if (!strings[i]) {
            ARROW_RETURN_NOT_OK(builder.AppendNull());
        } else {
            ARROW_RETURN_NOT_OK(builder.Append(strings[i], static_cast<int32_t>(lens[i])));
        }
    }
    return builder.Finish();
}

char* pdl_arrow_write_file(const char* path, int format,
                           const PdlArrowColumn* cols, size_t num_cols) {
    std::vector<std::shared_ptr<arrow::Field>> fields;
    std::vector<std::shared_ptr<arrow::Array>> arrays;
    fields.reserve(num_cols);
    arrays.reserve(num_cols);

    for (size_t i = 0; i < num_cols; ++i) {
        std::string t(cols[i].type_name);
        std::shared_ptr<arrow::DataType> dt;
        arrow::Result<std::shared_ptr<arrow::Array>> arr_res;

        if (t == "utf8") {
            dt = arrow::utf8();
            arr_res = build_string_array(cols[i].strings, cols[i].string_lens, cols[i].num_elements);
        } else if (t == "double") {
            dt = arrow::float64();
            arr_res = build_numeric_array<arrow::DoubleType, double>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "float") {
            dt = arrow::float32();
            arr_res = build_numeric_array<arrow::FloatType, float>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "sbyte") {
            dt = arrow::int8();
            arr_res = build_numeric_array<arrow::Int8Type, int8_t>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "byte") {
            dt = arrow::uint8();
            arr_res = build_numeric_array<arrow::UInt8Type, uint8_t>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "short") {
            dt = arrow::int16();
            arr_res = build_numeric_array<arrow::Int16Type, int16_t>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "ushort") {
            dt = arrow::uint16();
            arr_res = build_numeric_array<arrow::UInt16Type, uint16_t>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "long") {
            dt = arrow::int32();
            arr_res = build_numeric_array<arrow::Int32Type, int32_t>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "ulong") {
            dt = arrow::uint32();
            arr_res = build_numeric_array<arrow::UInt32Type, uint32_t>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "longlong") {
            dt = arrow::int64();
            arr_res = build_numeric_array<arrow::Int64Type, int64_t>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "ulonglong") {
            dt = arrow::uint64();
            arr_res = build_numeric_array<arrow::UInt64Type, uint64_t>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "cfloat") {
            dt = arrow::fixed_size_list(arrow::float32(), 2);
            auto child_res = build_numeric_array<arrow::FloatType, float>(cols[i].data, cols[i].num_elements * 2, nullptr);
            if (!child_res.ok()) {
                return dup_str("Failed to build cfloat child array: " + child_res.status().ToString());
            }
            arr_res = arrow::FixedSizeListArray::FromArrays(*child_res, 2);
        } else if (t == "cdouble") {
            dt = arrow::fixed_size_list(arrow::float64(), 2);
            auto child_res = build_numeric_array<arrow::DoubleType, double>(cols[i].data, cols[i].num_elements * 2, nullptr);
            if (!child_res.ok()) {
                return dup_str("Failed to build cdouble child array: " + child_res.status().ToString());
            }
            arr_res = arrow::FixedSizeListArray::FromArrays(*child_res, 2);
        } else {
            return dup_str("Unsupported PDL type for Arrow write: " + t);
        }

        if (!arr_res.ok()) {
            return dup_str("Failed to build Arrow array: " + arr_res.status().ToString());
        }
        fields.push_back(arrow::field(cols[i].name, dt));
        arrays.push_back(*arr_res);
    }

    auto schema = arrow::schema(fields);
    auto table  = arrow::Table::Make(schema, arrays);

    auto outfile_res = arrow::io::FileOutputStream::Open(path);
    if (!outfile_res.ok()) {
        return dup_str("Failed to open output file: " + outfile_res.status().ToString());
    }
    auto outfile = *outfile_res;

    if (format == 0) {
        auto writer_res = arrow::ipc::MakeFileWriter(outfile, schema);
        if (!writer_res.ok()) {
            return dup_str("Arrow MakeFileWriter failed: " + writer_res.status().ToString());
        }
        auto writer = *writer_res;
        auto st = writer->WriteTable(*table);
        if (!st.ok()) return dup_str("Arrow WriteTable failed: " + st.ToString());
        st = writer->Close();
        if (!st.ok()) return dup_str("Arrow writer Close failed: " + st.ToString());
    } else if (format == 1) {
        auto st = parquet::arrow::WriteTable(*table, arrow::default_memory_pool(), outfile, 65536);
        if (!st.ok()) return dup_str("Parquet WriteTable failed: " + st.ToString());
    } else {
        return dup_str("Unsupported format code");
    }

    auto close_st = outfile->Close();
    if (!close_st.ok()) return dup_str("Output file Close failed: " + close_st.ToString());
    return nullptr;
}

void pdl_arrow_buffer_free(uint8_t* buf) {
    std::free(buf);
}

PdlArrowTable* pdl_arrow_read_ipc_stream_buffer(const uint8_t* buf, size_t len) {
    PdlArrowTable* res = static_cast<PdlArrowTable*>(std::calloc(1, sizeof(PdlArrowTable)));
    if (!res) return nullptr;
    if (!buf && len > 0) {
        res->error = dup_str("Null buffer passed to pdl_arrow_read_ipc_stream_buffer");
        return res;
    }
    auto abuf   = std::make_shared<arrow::Buffer>(buf, static_cast<int64_t>(len));
    auto reader = std::make_shared<arrow::io::BufferReader>(abuf);
    auto stream_res = arrow::ipc::RecordBatchStreamReader::Open(reader);
    if (!stream_res.ok()) {
        res->error = dup_str("Arrow IPC stream open failed: " + stream_res.status().ToString());
        return res;
    }
    auto table_res = (*stream_res)->ToTable();
    if (!table_res.ok()) {
        res->error = dup_str("Arrow IPC stream ToTable failed: " + table_res.status().ToString());
        return res;
    }
    std::free(res);
    return table_to_pdl_arrow(*table_res);
}

char* pdl_arrow_write_ipc_stream_buffer(const PdlArrowColumn* cols, size_t num_cols,
                                        uint8_t** out_buf, size_t* out_len) {
    std::vector<std::shared_ptr<arrow::Field>> fields;
    std::vector<std::shared_ptr<arrow::Array>> arrays;
    fields.reserve(num_cols);
    arrays.reserve(num_cols);

    for (size_t i = 0; i < num_cols; ++i) {
        std::string t(cols[i].type_name);
        std::shared_ptr<arrow::DataType> dt;
        arrow::Result<std::shared_ptr<arrow::Array>> arr_res;

        if (t == "utf8") {
            dt = arrow::utf8();
            arr_res = build_string_array(cols[i].strings, cols[i].string_lens, cols[i].num_elements);
        } else if (t == "double") {
            dt = arrow::float64();
            arr_res = build_numeric_array<arrow::DoubleType, double>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "float") {
            dt = arrow::float32();
            arr_res = build_numeric_array<arrow::FloatType, float>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "sbyte") {
            dt = arrow::int8();
            arr_res = build_numeric_array<arrow::Int8Type, int8_t>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "byte") {
            dt = arrow::uint8();
            arr_res = build_numeric_array<arrow::UInt8Type, uint8_t>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "short") {
            dt = arrow::int16();
            arr_res = build_numeric_array<arrow::Int16Type, int16_t>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "ushort") {
            dt = arrow::uint16();
            arr_res = build_numeric_array<arrow::UInt16Type, uint16_t>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "long") {
            dt = arrow::int32();
            arr_res = build_numeric_array<arrow::Int32Type, int32_t>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "ulong") {
            dt = arrow::uint32();
            arr_res = build_numeric_array<arrow::UInt32Type, uint32_t>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "longlong") {
            dt = arrow::int64();
            arr_res = build_numeric_array<arrow::Int64Type, int64_t>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else if (t == "ulonglong") {
            dt = arrow::uint64();
            arr_res = build_numeric_array<arrow::UInt64Type, uint64_t>(cols[i].data, cols[i].num_elements, cols[i].valid_bitmap);
        } else {
            return dup_str("Unsupported PDL type for Arrow IPC stream write: " + t);
        }

        if (!arr_res.ok()) {
            return dup_str("Failed to build Arrow array: " + arr_res.status().ToString());
        }
        fields.push_back(arrow::field(cols[i].name, dt));
        arrays.push_back(*arr_res);
    }

    auto schema = arrow::schema(fields);
    auto table  = arrow::Table::Make(schema, arrays);

    auto out_res = arrow::io::BufferOutputStream::Create();
    if (!out_res.ok()) {
        return dup_str("BufferOutputStream::Create failed: " + out_res.status().ToString());
    }
    auto out = *out_res;
    auto writer_res = arrow::ipc::MakeStreamWriter(out, schema);
    if (!writer_res.ok()) {
        return dup_str("Arrow MakeStreamWriter failed: " + writer_res.status().ToString());
    }
    auto writer = *writer_res;
    auto st = writer->WriteTable(*table);
    if (!st.ok()) return dup_str("Arrow stream WriteTable failed: " + st.ToString());
    st = writer->Close();
    if (!st.ok()) return dup_str("Arrow stream writer Close failed: " + st.ToString());

    auto buf_res = out->Finish();
    if (!buf_res.ok()) return dup_str("BufferOutputStream::Finish failed: " + buf_res.status().ToString());
    auto buf = *buf_res;

    *out_len = static_cast<size_t>(buf->size());
    *out_buf = static_cast<uint8_t*>(std::malloc(*out_len > 0 ? *out_len : 1));
    if (!*out_buf) return dup_str("Out of memory allocating IPC stream buffer");
    if (*out_len > 0) {
        std::memcpy(*out_buf, buf->data(), *out_len);
    }
    return nullptr;
}
