# run 64-bit only
for f in $(build_props system vendor product odm); do
    set_prop "$f" ro.zygote zygote64
    set_prop "$f" ro.product.cpu.abilist arm64-v8a
    set_prop "$f" ro.product.cpu.abilist32 ""
    set_prop "$f" ro.product.cpu.abilist64 arm64-v8a
done
