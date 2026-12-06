@echo off
setlocal enabledelayedexpansion

for %%F in (*.ttf) do (
    set "name=%%~nF"
    set "ext=%%~xF"

    rem Convert characters to lowercase
    for %%A in (a b c d e f g h i j k l m n o p q r s t u v w x y z) do (
        set "name=!name:%%A=%%A!"
        set "ext=!ext:%%A=%%A!"
    )

    rem Replace spaces and dashes with underscores
    set "name=!name: =_!"
    set "name=!name:-=_!"

    rem Collapse consecutive underscores into one
    :collapse
    if not "!name:__=_!"=="!name!" (
        set "name=!name:__=_!"
        goto collapse
    )

    if not "%%~nxF"=="!name!!ext!" (
        ren "%%F" "!name!!ext!"
    )
)
