#include <pdl.h>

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
static int matvar_class_to_pdl_type(enum matio_classes class_type) {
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

static char *matvar_to_pdl (matvar_t * matvar, int onedr, pdl **ndarray) {
  int ndims = matvar->rank;
  int i, pdl_data_type;
  PDL_Indx * dims;
  if ( matvar->isComplex )
    return "matvar_to_pdl: Complex matlab variables not supported.";
  pdl_data_type = matvar_class_to_pdl_type(matvar->class_type);
  if ( pdl_data_type < 0 || pdl_data_type >= PDL_NTYPES )
    return matvar_class_no_pdl_type[matvar->class_type];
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
  *ndarray = my_pdl_wrap(matvar->data, pdl_data_type, dims, ndims,
                         delete_matvar_to_pdl_data, 0);
  matvar->mem_conserve = 1; // prevent matio freeing memory for data
  free(dims);
  return NULL;
}

/* at the end of the file, sets *matvar and *ndarray to NULL */
char *convert_next_matvar_to_pdl (mat_t * matfp,  matvar_t ** matvar, int onedr, pdl **ndarray) {
  *ndarray = NULL;
  *matvar = Mat_VarReadNext(matfp);
  if (*matvar == NULL )
    return NULL;
  return matvar_to_pdl(*matvar,onedr,ndarray); // calling code must call Mat_VarFree(matvar), also after an error
}

/*******************************************************
 *  pdl to matvar
 *******************************************************/

char *pdl_to_matvar (pdl * ndarray, char *varname, int onedw, matvar_t **matvar) {
  int ndims = ndarray->ndims;
  int i;
  enum matio_classes matvar_class_type;
  enum matio_types matvar_data_type;
  int opt =  MAT_F_DONT_COPY_DATA;
  size_t * dims;
  int tmp;
  char *err = pdl_type_to_matvar(ndarray->datatype, &matvar_class_type, &matvar_data_type);
  if (err) return err;
  dims = (size_t *)malloc(sizeof(size_t) * (ndims+1));
  for(i=0;i<ndims;i++) dims[i] = ndarray->dims[i];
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
  *matvar = Mat_VarCreate(varname,matvar_class_type, matvar_data_type,
                          ndims, dims, ndarray->data, opt);
  free(dims);
  return NULL;
}

/* sets *retval to the return value of Mat_VarWrite */
char *write_pdl_to_matlab_file (mat_t *mat, pdl *ndarray, char *varname, int onedw,
                                int compress, int *retval) {
  matvar_t * matvar;
  char *err = pdl_to_matvar(ndarray,varname,onedw,&matvar);
  if (err) return err;
  if ( compress == 1 ) *retval =  Mat_VarWrite(mat, matvar, MAT_COMPRESSION_ZLIB);
  else *retval =  Mat_VarWrite(mat, matvar, MAT_COMPRESSION_NONE);
  Mat_VarFree(matvar);
  return NULL;
}
