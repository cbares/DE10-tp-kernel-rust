#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <unistd.h>

#define W 1024
#define H 768
static uint32_t img[H][W];

int main(void)
{
	int fd = open("/dev/vfr", O_WRONLY);
	if (fd < 0) { perror("/dev/vfr"); return 1; }
	for (int n = 0; n < 600; n++) {
		for (int y = 0; y < H; y++)
			for (int x = 0; x < W; x++)
				img[y][x] = ((x + W - n * 8 % W) % W < 64) ? 0xffffff : 0x000040;
		lseek(fd, 0, SEEK_SET);
		for (size_t done = 0; done < sizeof(img); ) {
			ssize_t r = write(fd, (char *)img + done, sizeof(img) - done);
			if (r <= 0) { perror("write"); return 1; }
			done += r;
		}
	}
	return 0;
}
