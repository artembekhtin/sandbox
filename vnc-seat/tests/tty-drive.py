#!/usr/bin/env python3
"""Запуск TUI-команды в псевдотерминале: ждёт, жмёт Enter, печатает экран без ANSI.
Нужен, чтобы увидеть экран входа claude-personal без настоящего терминала.
  tty-drive.py <секунд_на_шаг> <число_Enter> команда [аргументы...]"""
import os, pty, re, select, sys, time

step, enters, cmd = float(sys.argv[1]), int(sys.argv[2]), sys.argv[3:]
pid, fd = pty.fork()
if pid == 0:
    os.environ.update(TERM="xterm-256color", COLUMNS="200", LINES="50")
    os.execvp(cmd[0], cmd)

buf = b""


def pump(sec):
    global buf
    end = time.time() + sec
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try:
                data = os.read(fd, 65536)
            except OSError:
                return
            if not data:
                return
            buf += data
            # Ответ на запрос позиции курсора, иначе часть TUI ждёт вечно
            if b"\x1b[6n" in data:
                os.write(fd, b"\x1b[1;1R")


pump(step)
for _ in range(enters):
    os.write(fd, b"\r")
    pump(step)
text = re.sub(rb"\x1b\[[0-9;?<>=]*[A-Za-z]|\x1b\][^\x07]*\x07|\x1b[()][A-Z0-9]|\x1b[=>]", b"", buf)
text = re.sub(rb"[\r\x00-\x08\x0b-\x1f]", b"\n", text)
out = "\n".join(l.rstrip() for l in text.decode("utf-8", "replace").split("\n") if l.strip())
print(out[-6000:])
try:
    os.kill(pid, 9)
except ProcessLookupError:
    pass
