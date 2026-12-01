// Programme client de /dev/vfr (sortie HDMI, modules vfr_dev et vfr_flip).
//
//   vfr_client          affiche un dégradé
//   vfr_client anim     fait défiler une barre, 600 images, et mesure la cadence
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define W 1024
#define H 768

static uint32_t img[H][W];	// 0xRRGGBB

static void die(const char *msg)
{
	perror(msg);
	exit(1);
}

// Envoie l'image complète au pilote.
static void write_frame(int fd)
{
	// TODO : revenir au début de /dev/vfr avec lseek, puis écrire img. write() peut n'écrire
	// qu'une partie : recommencer avec le reste. Vérifier chaque appel.
	(void)fd;
	fprintf(stderr, "write_frame : à compléter\n");
	exit(1);
}

// Dégradé : le rouge croît avec x, le vert avec y.
static void draw_gradient(void)
{
	// TODO : remplir img.
	img[0][0] = 0xffffff;
}

// Barre blanche verticale, large de 64 pixels, à la position x0 (modulo W).
static void draw_bar(uint32_t x0)
{
	// TODO : fond 0x000040.
	(void)x0;
}

static double now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec + t.tv_nsec * 1e-9;
}

int main(int argc, char **argv)
{
	int fd = open("/dev/vfr", O_WRONLY);

	if (fd < 0)
		die("/dev/vfr");

	if (argc > 1 && strcmp(argv[1], "anim") == 0) {
		double start = now();

		for (uint32_t n = 0; n < 600; n++) {
			draw_bar(n * 8);
			write_frame(fd);
		}
		printf("%.1f images par seconde\n", 600 / (now() - start));
	} else {
		draw_gradient();
		write_frame(fd);
	}

	close(fd);
	return 0;
}
