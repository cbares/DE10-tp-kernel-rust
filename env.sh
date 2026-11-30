# À sourcer dans chaque nouveau terminal : source env.sh
export ARCH=arm
export CROSS_COMPILE=arm-linux-gnueabihf-

# Vide mais définie : sinon un make du noyau à la main donne « 7.1.0+ » au lieu de
# « 7.1.0 », et les modules ne correspondent plus à ceux de la carte.
export LOCALVERSION="${LOCALVERSION-}"

# rustc, cargo et bindgen (rustup), pour le noyau et les modules en Rust
case ":$PATH:" in
    *":$HOME/.cargo/bin:"*) ;;
    *) [ -d "$HOME/.cargo/bin" ] && export PATH="$HOME/.cargo/bin:$PATH" ;;
esac

echo "ARCH=$ARCH CROSS_COMPILE=$CROSS_COMPILE LOCALVERSION=$LOCALVERSION"
