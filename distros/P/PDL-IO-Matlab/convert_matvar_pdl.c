#include "matlab_pdl.h"

/* Functions here return NULL for success, else an error message, so that only
   XS code calls barf. */

#define NO_PDL_TYPE(desc) \
  "matvar_to_pdl: No pdl data type corresponding to matlab data class '" desc "'"
/* indexed by enum matio_classes */
static char *matvar_class_no_pdl_type[] = {
  NO_PDL_TYPE("Undefined"),
  NO_PDL_TYPE("Cell Array"),
  NO_PDL_TYPE("Structure"),
  NO_PDL_TYPE("Object"),
  NO_PDL_TYPE("Character Array"),
  NO_PDL_TYPE("Sparse Array"),
  NO_PDL_TYPE("Double Precision Array"),
  NO_PDL_TYPE("Single Precision Array"),
  NO_PDL_TYPE("8-bit, signed integer array"),
  NO_PDL_TYPE("8-bit, unsigned integer array"),
  NO_PDL_TYPE("16-bit, signed integer array"),
  NO_PDL_TYPE("16-bit, unsigned integer array"),
  NO_PDL_TYPE("32-bit, signed integer array"),
  NO_PDL_TYPE("32-bit, unsigned integer array"),
  NO_PDL_TYPE("64-bit, signed integer array"),
  NO_PDL_TYPE("64-bit, unsigned integer array"),
  NO_PDL_TYPE("Function"),
  NO_PDL_TYPE("Opaque")
};
#undef NO_PDL_TYPE


/* enum matio_classes { */
/*     MAT_C_EMPTY    =  0, /\**< @brief Empty array                           *\/ */
/*     MAT_C_CELL     =  1, /\**< @brief Matlab cell array class               *\/ */
/*     MAT_C_STRUCT   =  2, /\**< @brief Matlab structure class                *\/ */
/*     MAT_C_OBJECT   =  3, /\**< @brief Matlab object class                   *\/ */
/*     MAT_C_CHAR     =  4, /\**< @brief Matlab character array class          *\/ */
/*     MAT_C_SPARSE   =  5, /\**< @brief Matlab sparse array class             *\/ */
/*     MAT_C_DOUBLE   =  6, /\**< @brief Matlab double-precision class         *\/ */
/*     MAT_C_SINGLE   =  7, /\**< @brief Matlab single-precision class         *\/ */
/*     MAT_C_INT8     =  8, /\**< @brief Matlab signed 8-bit integer class     *\/ */
/*     MAT_C_UINT8    =  9, /\**< @brief Matlab unsigned 8-bit integer class   *\/ */
/*     MAT_C_INT16    = 10, /\**< @brief Matlab signed 16-bit integer class    *\/ */
/*     MAT_C_UINT16   = 11, /\**< @brief Matlab unsigned 16-bit integer class  *\/ */
/*     MAT_C_INT32    = 12, /\**< @brief Matlab signed 32-bit integer class    *\/ */
/*     MAT_C_UINT32   = 13, /\**< @brief Matlab unsigned 32-bit integer class  *\/ */
/*     MAT_C_INT64    = 14, /\**< @brief Matlab unsigned 32-bit integer class  *\/ */
/*     MAT_C_UINT64   = 15, /\**< @brief Matlab unsigned 32-bit integer class  *\/ */
/*     MAT_C_FUNCTION = 16 /\**< @brief Matlab unsigned 32-bit integer class  *\/ */
/* }; */


/* PDL_INVALID: no corresponding PDL type */
static int matvar_class_to_pdl_type(enum matio_classes class_type, int is_complex) {
  if (is_complex)
    switch (class_type) {
      case MAT_C_SINGLE: return PDL_CF;
      case MAT_C_DOUBLE:
      case MAT_C_INT8:  case MAT_C_UINT8:
      case MAT_C_INT16: case MAT_C_UINT16:
      case MAT_C_INT32: case MAT_C_UINT32:
      case MAT_C_INT64: case MAT_C_UINT64: /* PDL has no complex integers */
                         return PDL_CD;
      default:           return PDL_INVALID;
    }
  switch (class_type) {
    case MAT_C_DOUBLE: return PDL_D;
    case MAT_C_SINGLE: return PDL_F;
    case MAT_C_INT8:   return PDL_SB;
    case MAT_C_UINT8:  return PDL_B;
    case MAT_C_INT16:  return PDL_S;
    case MAT_C_UINT16: return PDL_US;
    case MAT_C_INT32:  return PDL_L;
    case MAT_C_UINT32: return PDL_UL;
    case MAT_C_INT64:  return PDL_LL;
    case MAT_C_UINT64: return PDL_ULL;
    default:           return PDL_INVALID;
  }
}

static char *pdl_type_to_matvar(int datatype, enum matio_classes *class_type,
                                enum matio_types *data_type) {
#define PDL_MATVAR_TYPE(pdltype, name) \
    case pdltype: *class_type = MAT_C_##name; *data_type = MAT_T_##name; return NULL;
  switch (datatype) {
    PDL_MATVAR_TYPE(PDL_SB,  INT8)
    PDL_MATVAR_TYPE(PDL_B,   UINT8)
    PDL_MATVAR_TYPE(PDL_S,   INT16)
    PDL_MATVAR_TYPE(PDL_US,  UINT16)
    PDL_MATVAR_TYPE(PDL_L,   INT32)
    PDL_MATVAR_TYPE(PDL_UL,  UINT32)
    PDL_MATVAR_TYPE(PDL_LL,  INT64)
    PDL_MATVAR_TYPE(PDL_ULL, UINT64)
    PDL_MATVAR_TYPE(PDL_F,   SINGLE)
    PDL_MATVAR_TYPE(PDL_D,   DOUBLE)
    PDL_MATVAR_TYPE(PDL_CF,  SINGLE)
    PDL_MATVAR_TYPE(PDL_CD,  DOUBLE)
    case PDL_IND:
      return "pdl_to_matvar: The size of indx depends on the platform, convert to a type of known size such as longlong.";
    default:
      return "pdl_to_matvar: No matlab class corresponding to this pdl data type.";
  }
#undef PDL_MATVAR_TYPE
}

static void delete_matvar_to_pdl_data(pdl* p, size_t param)
{
  if (p->data)
    free(p->data);
  p->data = 0;
}

typedef void (*DelMagic)(pdl *, size_t param);
static void default_magic(pdl *p, size_t  pa) { p->data = 0; }
static pdl* my_pdl_wrap(void *data, int datatype, PDL_Indx dims[],
                        int ndims, DelMagic delete_magic, int delparam)
{
  pdl* npdl = PDL->pdlnew();
  PDL->setdims(npdl,dims,ndims);
  npdl->datatype = datatype;
  npdl->data = data;
  npdl->state |= PDL_DONTTOUCHDATA | PDL_ALLOCATED;
  if (delete_magic != NULL)
    PDL->add_deletedata_magic(npdl, (void *) delete_magic, delparam);
  else
    PDL->add_deletedata_magic(npdl, default_magic, 0);
  return npdl;
}

/* matio has separate arrays for the real and imaginary parts, in PDL they
   alternate. Calling code must free(*data). */
static char *complex_matvar_to_data(const matvar_t *matvar, void **data) {
  const mat_complex_split_t *split = matvar->data;
  size_t i, n = matvar_nelem(matvar);
  size_t size = matvar->class_type == MAT_C_SINGLE ? sizeof(PDL_Float) : sizeof(PDL_Double);
  if (n > 0 && (!split || !split->Re || !split->Im))
    return "matvar_to_pdl: Complex variable without data.";
  *data = malloc(n > 0 ? 2 * n * size : 1);
  if (!*data) return "matvar_to_pdl: Out of memory.";
#define INTERLEAVE(name, intype, outtype) \
    case MAT_C_##name: { \
      const intype *re = split->Re, *im = split->Im; \
      outtype *out = *data; \
      for (i = 0; i < n; i++) { \
        out[2*i]   = re[i]; \
        out[2*i+1] = im[i]; \
      } \
      break; \
    }
  if (n > 0)
    switch (matvar->class_type) {
      INTERLEAVE(SINGLE, PDL_Float,     PDL_Float)
      INTERLEAVE(DOUBLE, PDL_Double,    PDL_Double)
      INTERLEAVE(INT8,   PDL_SByte,     PDL_Double)
      INTERLEAVE(UINT8,  PDL_Byte,      PDL_Double)
      INTERLEAVE(INT16,  PDL_Short,     PDL_Double)
      INTERLEAVE(UINT16, PDL_Ushort,    PDL_Double)
      INTERLEAVE(INT32,  PDL_Long,      PDL_Double)
      INTERLEAVE(UINT32, PDL_ULong,     PDL_Double)
      INTERLEAVE(INT64,  PDL_LongLong,  PDL_Double)
      INTERLEAVE(UINT64, PDL_ULongLong, PDL_Double)
      default: break; /* matvar_class_to_pdl_type has excluded the others */
    }
#undef INTERLEAVE
  return NULL;
}

char *matvar_to_pdl(matvar_t *matvar, int onedr, pdl **ndarray) {
  int ndims = matvar->rank;
  int i, pdl_data_type;
  PDL_Indx * dims;
  void *data = matvar->data;
  pdl_data_type = matvar_class_to_pdl_type(matvar->class_type, matvar->isComplex);
  if ( pdl_data_type < 0 || pdl_data_type >= PDL_NTYPES )
    return matvar_class_no_pdl_type[matvar->class_type];
  if (matvar->isComplex) {
    char *err = complex_matvar_to_data(matvar, &data);
    if (err) return err;
  }
  dims = (PDL_Indx *)malloc(sizeof(PDL_Indx) * ndims);
  if (ndims == 2 && onedr != 0 ) {
    if (matvar->dims[0] == 1) {
      ndims = 1;
      dims[0] = matvar->dims[1];
    }
    else if (matvar->dims[1] == 1) {
      ndims = 1;
      dims[0] = matvar->dims[0];
    }
    else  for(i=0;i<ndims;i++) dims[i] = matvar->dims[i];
  }
  else for(i=0;i<ndims;i++) dims[i] = matvar->dims[i];
  *ndarray = my_pdl_wrap(data, pdl_data_type, dims, ndims,
                         delete_matvar_to_pdl_data, 0);
  if (!matvar->isComplex)
    matvar->mem_conserve = 1; // prevent matio freeing memory for data
  free(dims);
  return NULL;
}

/* Matlab has three arrays for sparse matrices: the values, in column-major order,
   their rows (ir), and for each column the index of its first value (jc). *which
   is like the result of whichND: (2,n), the row and the column of each value.
   *vals is byte for logical, float for single, else double: Matlab also
   stores doubles as integers in the file if that is shorter. */
char *matvar_sparse_to_pdls(const matvar_t *matvar, pdl **which, pdl **vals) {
  const mat_sparse_t *sparse = matvar->data;
  int is_complex = matvar->isComplex;
  size_t i, j;
  if (matvar->rank != 2 || !sparse)
    return "matvar_sparse_to_pdls: Sparse variable without data.";
  size_t rows = matvar->dims[0], cols = matvar->dims[1];
  if (!sparse->jc || (size_t)sparse->njc != cols + 1 || sparse->jc[0] != 0)
    return "matvar_sparse_to_pdls: Invalid column indices.";
  for (j = 0; j < cols; j++)
    if (sparse->jc[j] > sparse->jc[j+1])
      return "matvar_sparse_to_pdls: Invalid column indices.";
  size_t n = sparse->jc[cols]; /* the arrays can be longer, see nzmax in Matlab */
  if (n > 0 && (!sparse->ir || (size_t)sparse->nir < n))
    return "matvar_sparse_to_pdls: Invalid row indices.";
  for (i = 0; i < n; i++)
    if ((size_t)sparse->ir[i] >= rows)
      return "matvar_sparse_to_pdls: Invalid row indices.";
  if (n > 0 && (!sparse->data || (size_t)sparse->ndata < n))
    return "matvar_sparse_to_pdls: Sparse variable without data.";
  const void *re = sparse->data, *im = NULL;
  if (n > 0 && is_complex) {
    const mat_complex_split_t *split = sparse->data;
    re = split->Re;
    im = split->Im;
    if (!re || !im) return "matvar_sparse_to_pdls: Sparse variable without data.";
  }
  int datatype = matvar->isLogical ? PDL_B :
    matvar->data_type == MAT_T_SINGLE ? (is_complex ? PDL_CF : PDL_F) :
    (is_complex ? PDL_CD : PDL_D);
  size_t size = datatype == PDL_B ? sizeof(PDL_Byte) :
    datatype == PDL_F || datatype == PDL_CF ? sizeof(PDL_Float) : sizeof(PDL_Double);
  PDL_Indx *which_data = malloc(n > 0 ? 2 * n * sizeof(PDL_Indx) : 1);
  void *vals_data = malloc(n > 0 ? (is_complex ? 2 : 1) * n * size : 1);
  if (!which_data || !vals_data) {
    free(which_data);
    free(vals_data);
    return "matvar_sparse_to_pdls: Out of memory.";
  }
  for (j = 0; j < cols; j++)
    for (i = sparse->jc[j]; i < sparse->jc[j+1]; i++) {
      which_data[2*i]   = sparse->ir[i];
      which_data[2*i+1] = j;
    }
#define COPY(intype, outtype) { \
    const intype *in_re = re, *in_im = im; \
    outtype *out = vals_data; \
    if (is_complex) \
      for (i = 0; i < n; i++) { \
        out[2*i]   = in_re[i]; \
        out[2*i+1] = in_im[i]; \
      } \
    else \
      for (i = 0; i < n; i++) out[i] = in_re[i]; \
  }
#define COPY_TYPE(name, intype) \
    case MAT_T_##name: \
      if (datatype == PDL_B) COPY(intype, PDL_Byte) else COPY(intype, PDL_Double) \
      break;
  if (n > 0)
    switch (matvar->data_type) {
      COPY_TYPE(DOUBLE, PDL_Double)
      COPY_TYPE(INT8,   PDL_SByte)
      COPY_TYPE(UINT8,  PDL_Byte)
      COPY_TYPE(INT16,  PDL_Short)
      COPY_TYPE(UINT16, PDL_Ushort)
      COPY_TYPE(INT32,  PDL_Long)
      COPY_TYPE(UINT32, PDL_ULong)
      COPY_TYPE(INT64,  PDL_LongLong)
      COPY_TYPE(UINT64, PDL_ULongLong)
      case MAT_T_SINGLE:
        if (datatype == PDL_B) COPY(PDL_Float, PDL_Byte) else COPY(PDL_Float, PDL_Float)
        break;
      default:
        free(which_data);
        free(vals_data);
        return "matvar_sparse_to_pdls: Unknown type of data.";
    }
#undef COPY_TYPE
#undef COPY
  PDL_Indx dims[2] = {2, n};
  *which = my_pdl_wrap(which_data, PDL_IND, dims, 2, delete_matvar_to_pdl_data, 0);
  *vals = my_pdl_wrap(vals_data, datatype, dims + 1, 1, delete_matvar_to_pdl_data, 0);
  return NULL;
}

size_t matvar_nelem(const matvar_t *matvar) {
  size_t n = 1;
  int i;
  for (i = 0; i < matvar->rank; i++) n *= matvar->dims[i];
  return n;
}

/* [] that was never assigned, such as the elements of cell(2,3) */
int matvar_is_empty(const matvar_t *matvar) {
  if (!matvar || matvar->class_type == MAT_C_EMPTY) return 1;
#if MATIO_MAJOR_VERSION > 1 || (MATIO_MAJOR_VERSION == 1 && MATIO_MINOR_VERSION >= 6)
  if (matvar->class_type == MAT_C_OPAQUE) { /* matio 1.6.0 takes these in MAT73 for objects */
    const char *name = Mat_VarGetClassName(matvar);
    return name && strcmp(name, "canonical empty") == 0;
  }
#endif
  return 0;
}

/* At the end of the file, sets *matvar to NULL. Reads the data separately because
   Mat_VarReadNext does not report errors in that.
   Calling code must call Mat_VarFree(*matvar), also after an error. */
char *read_next_matvar(mat_t *matfp, matvar_t **matvar) {
  *matvar = Mat_VarReadNextInfo(matfp);
  if (!*matvar) return NULL;
  return Mat_VarReadDataAll(matfp, *matvar) ? "error reading the data" : NULL;
}

/* path is the name of a variable, then names of fields to descend into. Reads
   the data of only the last of them, into *matvar. After an error, *bad is the
   index in path of the name that the message is about.
   Calling code must call Mat_VarFree(*top), also after an error. */
char *read_matvar_path(mat_t *matfp, char **path, int npath, matvar_t **top,
                       matvar_t **matvar, int *bad) {
  *bad = 0;
  *matvar = *top = Mat_VarReadInfo(matfp, path[0]);
  if (!*top) return "no such variable";
  int i;
  for (i = 1; i < npath; i++) {
    *bad = i - 1;
    if ((*matvar)->class_type != MAT_C_STRUCT) return "not a struct";
    if (matvar_nelem(*matvar) != 1) return "not a 1x1 struct";
    *bad = i;
    *matvar = Mat_VarGetStructFieldByName(*matvar, path[i], 0);
    if (!*matvar) return "no such field";
  }
  return Mat_VarReadDataAll(matfp, *matvar) ? "error reading the data" : NULL;
}

/* Returns the number of bytes used, 0 if in does not start with valid UTF-8 */
static size_t utf8_to_codepoint(const uint8_t *in, size_t len, uint32_t *cp) {
  static const uint32_t min[] = {0, 0, 0x80, 0x800, 0x10000};
  size_t n = in[0] < 0x80 ? 1 : (in[0] & 0xE0) == 0xC0 ? 2 :
    (in[0] & 0xF0) == 0xE0 ? 3 : (in[0] & 0xF8) == 0xF0 ? 4 : 0;
  if (n == 0 || n > len) return 0;
  *cp = n == 1 ? in[0] : in[0] & (0x7F >> n);
  size_t i;
  for (i = 1; i < n; i++) {
    if ((in[i] & 0xC0) != 0x80) return 0;
    *cp = *cp << 6 | (in[i] & 0x3F);
  }
  return *cp < min[n] || *cp > 0x10FFFF ? 0 : n;
}

/* Matlab characters are UTF-16 code units, except that matio leaves UTF-8 data
   in version 5 files as bytes. Calling code must free(*chars). */
char *matvar_to_chars(const matvar_t *matvar, uint32_t **chars, size_t *nchars) {
  size_t nelem = matvar_nelem(matvar);
  int is_utf8 = matvar->data_type == MAT_T_UTF8;
  *nchars = 0;
  *chars = malloc(sizeof(uint32_t) * ((is_utf8 ? matvar->nbytes : nelem) + 1));
  if (!*chars) return "matvar_to_chars: Out of memory.";
  if (is_utf8) {
    const uint8_t *in = matvar->data, *end = in + matvar->nbytes;
    while (in < end && *nchars < nelem) {
      size_t used = utf8_to_codepoint(in, end - in, *chars + *nchars);
      if (!used) { (*chars)[*nchars] = *in; used = 1; } /* take it as Latin-1 */
      in += used;
      (*nchars)++;
    }
  }
  else {
    size_t i;
    for (i = 0; i < nelem; i++)
      (*chars)[i] = matvar->data_size == 1 ? ((uint8_t  *)matvar->data)[i] :
                    matvar->data_size == 2 ? ((uint16_t *)matvar->data)[i] :
                                             ((uint32_t *)matvar->data)[i];
    *nchars = nelem;
  }
  return NULL;
}

/* Writes chars[first], chars[first+step], ... to out, which must have room for
   4 bytes for each. Returns the number of bytes written. */
size_t chars_to_utf8(const uint32_t *chars, size_t nchars, size_t first,
                            size_t step, char *out) {
  char *start = out;
  size_t i;
  for (i = first; i < nchars; i += step) {
    uint32_t c = chars[i];
    if (c >= 0xD800 && c < 0xDC00 && i + step < nchars &&
        chars[i+step] >= 0xDC00 && chars[i+step] < 0xE000) {
      i += step;
      c = 0x10000 + ((c - 0xD800) << 10) + (chars[i] - 0xDC00);
    }
    else if ((c >= 0xD800 && c < 0xE000) || c > 0x10FFFF)
      c = 0xFFFD; /* half a surrogate pair */
    if (c < 0x80) *out++ = c;
    else {
      if (c < 0x800) *out++ = 0xC0 | c >> 6;
      else {
        if (c < 0x10000) *out++ = 0xE0 | c >> 12;
        else {
          *out++ = 0xF0 | c >> 18;
          *out++ = 0x80 | (c >> 12 & 0x3F);
        }
        *out++ = 0x80 | (c >> 6 & 0x3F);
      }
      *out++ = 0x80 | (c & 0x3F);
    }
  }
  return out - start;
}

/*******************************************************
 *  pdl to matvar
 *******************************************************/

/* The opposite of complex_matvar_to_data. Calling code must free(split->Re),
   which holds both parts. */
static char *complex_pdl_to_split(const pdl *ndarray, mat_complex_split_t *split) {
  size_t i, n = ndarray->nvals;
  size_t size = ndarray->datatype == PDL_CF ? sizeof(PDL_Float) : sizeof(PDL_Double);
  split->Re = malloc(n > 0 ? 2 * n * size : 1);
  if (!split->Re) return "pdl_to_matvar: Out of memory.";
  split->Im = (char *)split->Re + n * size;
#define SPLIT(type) { \
    const type *in = ndarray->data; \
    type *re = split->Re, *im = split->Im; \
    for (i = 0; i < n; i++) { \
      re[i] = in[2*i]; \
      im[i] = in[2*i+1]; \
    } \
  }
  if (ndarray->datatype == PDL_CF) SPLIT(PDL_Float) else SPLIT(PDL_Double)
#undef SPLIT
  return NULL;
}

/* split is only used for complex data. Calling code must free(split->Re) after
   it has finished with *matvar, also after an error. */
static char *pdl_to_matvar (pdl * ndarray, char *varname, int onedw,
                            mat_complex_split_t *split, matvar_t **matvar) {
  int ndims = ndarray->ndims;
  int i;
  enum matio_classes matvar_class_type;
  enum matio_types matvar_data_type;
  int opt =  MAT_F_DONT_COPY_DATA;
  size_t * dims;
  int tmp;
  char *err = pdl_type_to_matvar(ndarray->datatype, &matvar_class_type, &matvar_data_type);
  if (err) return err;
  dims = (size_t *)malloc(sizeof(size_t) * (ndims+2));
  for(i=0;i<ndims;i++) dims[i] = ndarray->dims[i];
  if (ndims == 0) { /* scalars are 1x1 in Matlab */
    ndims = 2;
    dims[0] = dims[1] = 1;
  }
  if (ndims == 1 ) {
    if ( onedw == 1) {
      ndims = 2;
      dims[1] = 1;
    }
    else if ( onedw == 2) {
      ndims = 2;
      tmp = dims[0];
      dims[0] = 1;
      dims[1] = tmp;
     }
  }
  void *data = ndarray->data;
  if (ndarray->datatype == PDL_CF || ndarray->datatype == PDL_CD) {
    err = complex_pdl_to_split(ndarray, split);
    if (err) {
      free(dims);
      return err;
    }
    data = split;
    opt |= MAT_F_COMPLEX;
  }
  *matvar = Mat_VarCreate(varname,matvar_class_type, matvar_data_type,
                          ndims, dims, data, opt);
  free(dims);
  return NULL;
}

/* sets *retval to the return value of Mat_VarWrite */
char *write_pdl_to_matlab_file (mat_t *mat, pdl *ndarray, char *varname, int onedw,
                                int compress, int *retval) {
  matvar_t * matvar;
  mat_complex_split_t split = {NULL, NULL};
  char *err = pdl_to_matvar(ndarray,varname,onedw,&split,&matvar);
  if (err) {
    free(split.Re);
    return err;
  }
  if ( compress == 1 ) *retval =  Mat_VarWrite(mat, matvar, MAT_COMPRESSION_ZLIB);
  else *retval =  Mat_VarWrite(mat, matvar, MAT_COMPRESSION_NONE);
  Mat_VarFree(matvar);
  free(split.Re);
  return NULL;
}
