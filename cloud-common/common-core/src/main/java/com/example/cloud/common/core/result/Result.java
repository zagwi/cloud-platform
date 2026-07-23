package com.example.cloud.common.core.result;

import lombok.Data;

import java.io.Serializable;

/**
 * 统一响应结构
 */
@Data
public class Result<T> implements Serializable {

    private int code;
    private String message;
    private T data;
    private long timestamp = System.currentTimeMillis();

    public static <T> Result<T> ok() {
        return build(ResultCode.SUCCESS, null);
    }

    public static <T> Result<T> ok(T data) {
        return build(ResultCode.SUCCESS, data);
    }

    public static <T> Result<T> fail(String message) {
        Result<T> r = build(ResultCode.FAILURE, null);
        r.setMessage(message);
        return r;
    }

    public static <T> Result<T> fail(ResultCode code, String message) {
        Result<T> r = build(code, null);
        r.setMessage(message);
        return r;
    }

    public static <T> Result<T> build(ResultCode code, T data) {
        Result<T> r = new Result<>();
        r.setCode(code.getCode());
        r.setMessage(code.getMessage());
        r.setData(data);
        return r;
    }
}
