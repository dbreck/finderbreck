import cairo,sys
out,*names=sys.argv[1:]; x,y,w,h=170,120,1260,790
m=cairo.ImageSurface(cairo.FORMAT_RGB24,w*2,h*((len(names)+1)//2)); c=cairo.Context(m)
for i,n in enumerate(names):
    c.save(); c.rectangle(i%2*w,i//2*h,w,h); c.clip(); c.set_source_surface(cairo.ImageSurface.create_from_png(n),i%2*w-x,i//2*h-y); c.paint(); c.restore()
m.write_to_png(out)
