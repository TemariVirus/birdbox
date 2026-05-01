# Birdbox

Birdbox is a compiler for Brainfuck code. Currently only supports x64 Linux.

Brainfuck is an esoteric language that is extremely impractical to use,
and will probably drive you insane upon viewing its code, similar to the monsters in Bird Box.

## Writing Brainfuck code

| Command | Meaning                                                                                                                                                                              |
| ------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `>`     | Increment the data pointer by one.                                                                                                                                                   |
| `<`     | Decrement the data pointer by one. Does not wrap around at 0, possibly leading to a segfault.                                                                                        |
| `+`     | Increment the byte at the data pointer by one modulo 256.                                                                                                                            |
| `-`     | Decrement the byte at the data pointer by one modulo 256.                                                                                                                            |
| `.`     | Output the byte at the data pointer to stdout.                                                                                                                                       |
| `,`     | Accept one byte of input from stdin, storing its value in the byte at the data pointer.                                                                                              |
| `[`     | If the byte at the data pointer is zero, then instead of moving the instruction pointer forward to the next command, jump it forward to the command after the matching `]` command.  |
| `]`     | If the byte at the data pointer is non-zero, then instead of moving the instruction pointer forward to the next command, jump it back to the command after the matching `[` command. |

A Brainfuck program is a sequence of the above commands.
The commands are executed sequentially (according to the instruction pointer which increments by 1 after each command), except on `[` and `]` commands which may modify the instruction pointer.
When the last command is executed, the program exits with status code 0.

A Brainfuck program has access to an array of 1-byte memory cells, accessed via the data pointer (which starts at 0). The amount of memory cells is decided by a compiler option. Attempting to access a memory cell outside of the array results in a segmentation fault.

Characters other than the above commands are silently ignored by the compiler. You may use them to add comments to your code.

## TODO

- [x] implement all commands in x64 Linux backend
- [ ] compiler frontend
- [ ] examples
- [ ] PE/COFF binaries for Windows?
- [ ] optimization passes?
