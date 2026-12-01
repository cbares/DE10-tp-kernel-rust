// Programme client de /dev/fb0 (LCD de la VEEK-MT2S, pilote altvipfb).
//
//   fb_client          affiche une mire
//   fb_client anim     fait rebondir un carré pendant 10 s
#include <fcntl.h>
#include <linux/fb.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

struct screen {
	int fd;
	uint32_t width, height;	// en pixels
	size_t stride;		// octets d'une ligne
	size_t size;		// octets de l'image
	uint8_t *mem;		// l'image affichée
};

static void die(const char *msg)
{
	perror(msg);
	exit(1);
}

// Ouvre l'écran et projette l'image dans la mémoire du programme.
static void screen_open(struct screen *s, const char *path)
{
	struct fb_var_screeninfo var;
	struct fb_fix_screeninfo fix;

	s->fd = open(path, O_RDWR);
	if (s->fd < 0)
		die(path);
	// TODO : lire var (FBIOGET_VSCREENINFO) et fix (FBIOGET_FSCREENINFO) avec ioctl. Refuser
	// un écran qui n'a pas 32 bits par pixel. Remplir s (xres, yres, line_length, smem_len),
	// puis projeter l'image avec mmap (MAP_SHARED) dans s->mem. Vérifier chaque appel.
	(void)var;
	(void)fix;
	fprintf(stderr, "screen_open : à compléter\n");
	exit(1);
}

// Remplit un rectangle, coupé aux bords de l'écran. Couleur 0xRRGGBB.
static void fill_rect(struct screen *s, uint32_t x, uint32_t y, uint32_t w, uint32_t h,
		      uint32_t color)
{
	// TODO : le pixel (x, y) est à l'octet y * s->stride + x * 4 de s->mem.
	(void)s; (void)x; (void)y; (void)w; (void)h; (void)color;
}

// Huit barres verticales de couleurs différentes.
static void draw_bars(struct screen *s)
{
	// TODO
	fill_rect(s, 0, 0, s->width, s->height, 0xff0000);
}

// Fait rebondir un carré pendant 10 s, à environ 60 images par seconde.
static void animate(struct screen *s)
{
	// TODO : à chaque image, effacer le carré, le déplacer, le redessiner, puis attendre 16 ms
	// avec nanosleep.
	(void)s;
	(void)nanosleep;
}

int main(int argc, char **argv)
{
	struct screen s = { 0 };

	screen_open(&s, "/dev/fb0");
	printf("%ux%u, %zu octets par ligne, %zu octets\n", s.width, s.height, s.stride, s.size);

	if (argc > 1 && strcmp(argv[1], "anim") == 0)
		animate(&s);
	else
		draw_bars(&s);

	munmap(s.mem, s.size);
	close(s.fd);
	return 0;
}
