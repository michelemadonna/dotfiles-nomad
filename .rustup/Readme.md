##apt
rustup toolchain link system /usr

##Macports
rustup toolchain link system /opt/local

##brew
rustup toolchain link system "$(brew --prefix rust)"


rustup default system

rustup show
rustup run system rustc --version
rustup run system cargo --version