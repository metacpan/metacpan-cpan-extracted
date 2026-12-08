// Copyright (c) 2026 Yuki Kimoto
// MIT License

#include "spvm_native.h"
#include "uv.h"
#include "spvm_uv.h"

static const char* FILE_NAME = "UV/Handle/Idle.c";

void boot_UV__Handle__Idle() {}

static void UV__Handle__Idle__idle_cb(uv_idle_t* uv_handle) {
  
  int32_t error_id = 0;
  
  SPVM__UV__Handle__HANDLE_DATA* uv_handle_data = (SPVM__UV__Handle__HANDLE_DATA*)uv_handle->data;
  
  SPVM_ENV* env = uv_handle_data->env;
  SPVM_VALUE* stack = env->new_stack(env);
  
  int32_t scope_id = env->enter_scope(env, stack);
  
  SPVM_OBJ* obj_uv_handle = uv_handle_data->obj_uv_handle;
  SPVM_OBJ* obj_cb = env->get_field_object_by_name(env, stack, obj_uv_handle, "idle_cb", &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) {
    spvm_diag("[Unexpected Error][An exception is converted to a warning in UV__Handle__Idle__idle_cb]\nGetting UV::Handle::Idle#idle_cb field failed.");
    goto END_OF_FUNC;
  }
  
  if (!obj_cb) {
    spvm_diag("[Unexpected Error][An exception is converted to a warning in UV__Handle__Idle__idle_cb]\n`idle_cb` is NULL.");
    goto END_OF_FUNC;
  }
  
  stack[0].oval = obj_cb;
  stack[1].oval = obj_uv_handle;
  env->call_instance_method_by_name(env, stack, "", 2, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) {
    spvm_diag("[An exception is converted to a warning in UV__Handle__Idle__idle_cb]\n`idle_cb` failed. exception='%s'", env->get_exception_chars(env, stack));
    goto END_OF_FUNC;
  }
  
  END_OF_FUNC:
  
  env->leave_scope(env, stack, scope_id);
  
  env->free_stack(env, stack);
  
  return;
}

int32_t SPVM__UV__Handle__Idle__start(SPVM_ENV* env, SPVM_VALUE* stack) {
  
  int32_t error_id = 0;
  
  SPVM_OBJ* obj_uv_idle = stack[0].oval;
  SPVM_OBJ* obj_cb = stack[1].oval;
  
  if (!obj_cb) {
    return env->die(env, stack, "$cb must be defined.", __func__, FILE_NAME, __LINE__);
  }
  
  uv_idle_t* uv_idle = env->get_pointer(env, stack, obj_uv_idle);
  
  // Reject start on closing handle
  if (uv_is_closing((uv_handle_t*)uv_idle)) {
    return env->die(env, stack, "The handle is closing.", __func__, FILE_NAME, __LINE__);
  }
  
  SPVM__UV__Handle__HANDLE_DATA* uv_idle_data = uv_idle->data;
  
  int32_t status = uv_idle_start(uv_idle, UV__Handle__Idle__idle_cb);
  
  if (!(status == 0)) {
    return env->die(env, stack, "uv_idle_start failed. status=%d.", __func__, FILE_NAME, __LINE__, status);
  }
  
  env->set_field_object_by_name(env, stack, obj_uv_idle, "idle_cb", obj_cb, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  return 0;
}

int32_t SPVM__UV__Handle__Idle__stop(SPVM_ENV* env, SPVM_VALUE* stack) {
  
  int32_t error_id = 0;
  
  SPVM_OBJ* obj_uv_idle = stack[0].oval;
  
  SPVM_OBJ* obj_loop = env->get_field_object_by_name(env, stack, obj_uv_idle, "loop", &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  uv_idle_t* uv_idle = env->get_pointer(env, stack, obj_uv_idle);
  
  if (!uv_is_closing((uv_handle_t*)uv_idle) && obj_loop) {
    int32_t status = uv_idle_stop(uv_idle);
    
    if (!(status == 0)) {
      return env->die(env, stack, "uv_idle_stop failed. status=%d.", __func__, FILE_NAME, __LINE__, status);
    }
  }
  
  env->set_field_object_by_name(env, stack, obj_uv_idle, "idle_cb", NULL, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  return 0;
}

int32_t SPVM__UV__Handle__Idle__new(SPVM_ENV* env, SPVM_VALUE* stack) {
  
  int32_t error_id = 0;
  
  uv_idle_t* uv_idle = env->new_memory_block(env, stack, sizeof(uv_idle_t));
  
  SPVM__UV__Handle__HANDLE_DATA* uv_handle_data = env->new_memory_block(env, stack, sizeof(SPVM__UV__Handle__HANDLE_DATA));
  uv_handle_data->env = env;
  uv_handle_data->stack = stack;
  
  uv_idle->data = uv_handle_data;
  
  SPVM_OBJ* obj_uv_idle = env->new_pointer_object_by_name(env, stack, "UV::Handle::Idle", uv_idle, &error_id, __func__, FILE_NAME, __LINE__);
  if (error_id) return error_id;
  
  uv_handle_data->obj_uv_handle = obj_uv_idle;
  
  stack[0].oval = obj_uv_idle;
  
  return 0;
}
