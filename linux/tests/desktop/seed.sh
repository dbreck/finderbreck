[ -f /.dockerenv ] || { echo "seed.sh empties the home folder; container only"; exit 1; }
cd ~; chmod -R u+w .local/share/Trash 2>/dev/null; rm -rf .config/user-dirs.* .config/finderbreck .config/gtk-3.0 .local/share/Trash/* .cache/thumbnails; find . -mindepth 1 -maxdepth 1 ! -name ".*" -exec rm -rf {} +; xdg-user-dirs-update; mkdir -p Documents/Taxes "Documents/Family Tree" Pictures/Beach Projects/samba-notes Downloads
echo '{"name":"x"}' > Projects/package.json; printf '# Samba notes\n\nShare on danlinux:\n\n    [public]\n    path = /srv/public\n' > Projects/samba-notes/README.md; printf '#!/bin/bash\nset -e\nfor d in Documents Pictures; do\n  rsync -a "$HOME/$d" /mnt/backup/\ndone\necho "Backup done"\n' > backup.sh; chmod +x backup.sh
for i in 1 2 3 4 5 6; do cp /usr/share/backgrounds/$(ls /usr/share/backgrounds | grep -E 'png|jpg|jxl|webp' | head -1) Pictures/Beach/ 2>/dev/null; done
python3 - <<P
import cairo,math,os
for n,(a,b) in enumerate([((.1,.5,.9),(1,.8,.5)),((.9,.4,.3),(.3,.1,.4)),((.2,.7,.6),(.95,.9,.7))],1):
    s=cairo.ImageSurface(cairo.FORMAT_RGB24,1200,800);c=cairo.Context(s);g=cairo.LinearGradient(0,0,0,800);g.add_color_stop_rgb(0,*a);g.add_color_stop_rgb(1,*b);c.set_source(g);c.paint();c.set_source_rgba(1,1,1,.8);c.arc(850,250,90,0,7);c.fill();s.write_to_png(os.path.expanduser(f"~/Pictures/Beach/beach {n}.png"))
s=cairo.PDFSurface(os.path.expanduser("~/Documents/Taxes/2025 return.pdf"),612,792);c=cairo.Context(s);c.set_font_size(28);c.move_to(70,100);c.show_text("2025 Tax Return");c.show_page();s.finish()
P
seq 2000 > "Documents/server log.txt"; touch .hiddenfile; (cd Projects && zip -qr ~/Downloads/samba-notes.zip samba-notes)
