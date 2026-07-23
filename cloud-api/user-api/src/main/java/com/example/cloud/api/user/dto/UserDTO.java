package com.example.cloud.api.user.dto;

import lombok.Data;

import java.io.Serializable;

@Data
public class UserDTO implements Serializable {

    private Long id;
    private String username;
    private String nickname;
    private String email;
    private Integer status;
}
