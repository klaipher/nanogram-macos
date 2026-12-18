#import "ocr.h"

#include <vector>
#include <utility>
#include <string>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include "genann.h"
#import <CoreGraphics/CoreGraphics.h>

#ifndef max
#define max(a, b) (a>b ? a : b)
#define min(a, b) (a<b ? a : b)
#endif

NSArray *binarizeAndFindCharacters(CGImage *inBmp, CGImage **outBinaryImage) {
    constexpr size_t maximumPixels = 256u * 1024u * 1024u / 4u;
    if (outBinaryImage == nullptr || inBmp == nullptr || CGImageGetWidth(inBmp) < 2 || CGImageGetHeight(inBmp) < 2 ||
        CGImageGetWidth(inBmp) > maximumPixels / CGImageGetHeight(inBmp)) {
        return nil;
    }
    CGImageRef imageRef = inBmp;
    uint32_t width = (uint32_t)CGImageGetWidth(imageRef);
    uint32_t height = (uint32_t)CGImageGetHeight(imageRef);
    
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    if (!colorSpace) return nil;
    uint8_t *bitmapPixels = (uint8_t *)calloc(height * width * 4, sizeof(unsigned char));
    if (!bitmapPixels) {
        CGColorSpaceRelease(colorSpace);
        return nil;
    }
    NSUInteger bytesPerPixel = 4;
    NSUInteger bytesPerRow = bytesPerPixel * width;
    NSUInteger bitsPerComponent = 8;
    CGContextRef context = CGBitmapContextCreate(bitmapPixels, width, height, bitsPerComponent, bytesPerRow, colorSpace, kCGImageAlphaNoneSkipFirst);
    CGColorSpaceRelease(colorSpace);
    if (!context) {
        free(bitmapPixels);
        return nil;
    }
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), imageRef);
    CGContextRelease(context);
    
    uint8_t *outPixels = (uint8_t *)malloc(width * height * 1);
    if (!outPixels) {
        free(bitmapPixels);
        return nil;
    }
    
	uint32_t histogram[256]={0};
	uint64_t intensitySum=0;
	for(unsigned int y=0;y<height;y++){
		for(unsigned int x=0;x<width;x++){
            uint8_t *px = bitmapPixels + (bytesPerRow * y) + x * 4;
            uint8_t r = *(px + 1);
            uint8_t g = *(px + 2);
            uint8_t b = *(px + 3);
            int l = (r + g + b)/3.0;
            outPixels[(width * y) + x]=l;
			histogram[l]++;
			intensitySum+=l;
		}
	}
	uint32_t threshold=0;
	double best_sigma = 0.0;

	uint32_t first_class_pixel_count = 0;
	uint64_t first_class_intensity_sum = 0;

	for (int thresh = 0; thresh < 255; ++thresh) {
		first_class_pixel_count += histogram[thresh];
		first_class_intensity_sum += static_cast<uint64_t>(thresh) * histogram[thresh];
        if (first_class_pixel_count == 0 || first_class_pixel_count == width * height) continue;

		double first_class_prob = first_class_pixel_count / (double) (width*height);
		double second_class_prob = 1.0 - first_class_prob;

		double first_class_mean = first_class_intensity_sum / (double) first_class_pixel_count;
		double second_class_mean = (intensitySum - first_class_intensity_sum) / (double) ((width*height) - first_class_pixel_count);

		double mean_delta = first_class_mean - second_class_mean;

		double sigma = first_class_prob * second_class_prob * mean_delta * mean_delta;

		if (sigma > best_sigma) {
			best_sigma = sigma;
			threshold = thresh;
		}
	}

	for(unsigned int y=0;y<height;y++){
		for(unsigned int x=0;x<width;x++){
            uint8_t *px = bitmapPixels + (bytesPerRow * y) + x * 4;
            uint8_t r = *(px + 1);
            uint8_t g = *(px + 2);
            uint8_t b = *(px + 3);
            outPixels[(width * y) + x]=(r<threshold && g<threshold && b<threshold) ? (unsigned char)255 : (unsigned char)0;
		}
	}

    free(bitmapPixels);

	// remove any single pixels without adjacent ones - these are usually noise
	for(unsigned int y=height/2;y<height-1;y++){
		for(unsigned int x=1;x<width-1;x++){
            if(outPixels[width * y + x]>0
               && outPixels[width * y + x +1]==0
               && outPixels[width * y + x -1]==0
               && outPixels[width * (y + 1) + x]==0
               && outPixels[width * (y - 1) + x]==0){
                outPixels[width * y + x]=0;
            }
		}
	}
    
	// search from the bottom up for continuous areas of mostly empty pixels
	unsigned int consecutiveEmptyRows=0;
	std::vector<std::pair<unsigned int, unsigned int>> emptyAreaYs;
	for(unsigned int y=height-1;y>=height/2;y--){
		unsigned int consecutiveEmptyPixels=0;
		unsigned int maxEmptyPixels=0;
		for(unsigned int x=0;x<width;x++){
            if(outPixels[width * y + x]==0){
                consecutiveEmptyPixels++;
			}else{
				maxEmptyPixels=max(maxEmptyPixels, consecutiveEmptyPixels);
				consecutiveEmptyPixels=0;
			}
		}
		maxEmptyPixels=max(maxEmptyPixels, consecutiveEmptyPixels);
		if(maxEmptyPixels>width/10*8){
			consecutiveEmptyRows++;
		}else if(consecutiveEmptyRows>0){
			emptyAreaYs.emplace_back(y, y+consecutiveEmptyRows);
			consecutiveEmptyRows=0;
		}
	}

    NSMutableArray *result = [NSMutableArray array];
	// using the areas found above, do the same thing but horizontally and between them in an attempt to ultimately find the bounds of the MRZ characters
	for(std::vector<std::pair<unsigned int, unsigned int>>::iterator p=emptyAreaYs.begin();p!=emptyAreaYs.end();++p){
		std::vector<std::pair<unsigned int, unsigned int>>::iterator next=std::next(p);
		if(next!=emptyAreaYs.end()){
			unsigned int lineHeight=p->first-next->second;
			// An MRZ line can't really be this thin so this probably isn't one
			if(lineHeight<10)
				continue;
			unsigned int consecutiveEmptyCols=0;
			std::vector<std::pair<unsigned int, unsigned int>> emptyAreaXs;
			for(unsigned int x=0;x<width;x++){
				unsigned int consecutiveEmptyPixels=0;
				unsigned int maxEmptyPixels=0;
				unsigned int bottomFilledPixels=0; // count these separately because we want those L's recognized correctly
				for(unsigned int y=next->second;y<p->first;y++){
					if(outPixels[width * y + x]==0){
						consecutiveEmptyPixels++;
					}else{
						maxEmptyPixels=max(maxEmptyPixels, consecutiveEmptyPixels);
						consecutiveEmptyPixels=0;
						if(y>p->first-3)
							bottomFilledPixels++;
					}
				}
				maxEmptyPixels=max(maxEmptyPixels, consecutiveEmptyPixels);
				if(lineHeight-maxEmptyPixels<lineHeight/10 && bottomFilledPixels==0){
					consecutiveEmptyCols++;
				}else if(consecutiveEmptyCols>0){
					emptyAreaXs.emplace_back(x-consecutiveEmptyCols, x);
					consecutiveEmptyCols=0;
				}
			}
			if(consecutiveEmptyCols>0){
				emptyAreaXs.emplace_back(width-consecutiveEmptyCols, width);
			}
			if(emptyAreaXs.size()>30){
				bool foundLeftPadding=false;
                NSMutableArray *rects = [NSMutableArray array];
				for(std::vector<std::pair<unsigned int, unsigned int>>::iterator h=emptyAreaXs.begin();h!=emptyAreaXs.end();++h){
					std::vector<std::pair<unsigned int, unsigned int>>::iterator nextH=std::next(h);
					if(!foundLeftPadding && h->second-h->first>width/35){
						foundLeftPadding=true;
					}else if(foundLeftPadding && h->second-h->first>width/30){
						if(rects.count>=30){
							break;
						}else{
							// restart the search because now we've (hopefully) found the real padding
                            [rects removeAllObjects];
						}
					}
					if(nextH!=emptyAreaXs.end() && foundLeftPadding){
						unsigned int top=next->second;
						unsigned int bottom=p->first;
						// move the top and bottom edges towards each other as part of normalization
						for(unsigned int y=top;y<bottom;y++){
							bool found=false;
							for(unsigned int x=h->second; x<nextH->first; x++){
								if(outPixels[width * y + x]!=0){
									top=y;
									found=true;
									break;
								}
							}
							if(found)
								break;
						}
						for(unsigned int y=bottom;y>top;y--){
							bool found=false;
							for(unsigned int x=h->second; x<nextH->first; x++){
								if(outPixels[width * y + x]!=0){
									bottom=y;
									found=true;
									break;
								}
							}
							if(found)
								break;
						}
						if(bottom-top<lineHeight/2)
							continue;
						if(rects.count < 44){
                            CGRect rect = CGRectMake(h->second, top, nextH->first - h->second, bottom - top);
                            [rects addObject:[NSValue valueWithRect:rect]];
						}
					}
				}
                [result addObject:rects];
				if((rects.count>=44 && result.count == 2) || (rects.count>=30 && result.count==3)){
					break;
				}
			}
		}
	}
    
    if (result.count == 0 || [result.firstObject count] == 0) {
        free(outPixels);
        return nil;
    }
    colorSpace = CGColorSpaceCreateDeviceGray();
    if (!colorSpace) {
        free(outPixels);
        return nil;
    }
    context = CGBitmapContextCreate(outPixels, width, height, 8, width, colorSpace, kCGImageAlphaNone);
    CGColorSpaceRelease(colorSpace);
    if (!context) {
        free(outPixels);
        return nil;
    }
    *outBinaryImage = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    free(outPixels);
    if (!*outBinaryImage) return nil;
    return result;
}

NSString *performRecognition(CGImage *bitmap, int numRows, int numCols, NSData *nnData)
{
	struct genann* ann=genann_init(150, 1, 90, 37);
    if (!ann) return nil;
    if (nnData.length < sizeof(double)*ann->total_weights) {
        genann_free(ann);
        return nil;
    }
    memcpy(ann->weight, nnData.bytes, sizeof(double)*ann->total_weights);
	
    NSMutableString *res = [NSMutableString string];
	const char* alphabet="ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890<";
    
    CGImageRef imageRef = bitmap;
    uint32_t width = (uint32_t)CGImageGetWidth(imageRef);
    uint32_t height = (uint32_t)CGImageGetHeight(imageRef);
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceGray();
    if (!colorSpace) {
        genann_free(ann);
        return nil;
    }
    uint8_t *bitmapPixels = (uint8_t *)calloc(height * width * 1, sizeof(unsigned char));
    if (!bitmapPixels) {
        CGColorSpaceRelease(colorSpace);
        genann_free(ann);
        return nil;
    }
    NSUInteger bytesPerPixel = 1;
    NSUInteger bytesPerRow = bytesPerPixel * width;
    NSUInteger bitsPerComponent = 8;
    CGContextRef context = CGBitmapContextCreate(bitmapPixels, width, height, bitsPerComponent, bytesPerRow, colorSpace, kCGImageAlphaNone);
    CGColorSpaceRelease(colorSpace);
    if (!context) {
        free(bitmapPixels);
        genann_free(ann);
        return nil;
    }
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), imageRef);
    CGContextRelease(context);
    
	double nnInput[150];
	for(int row=0;row<numRows;row++){
		for(int col=0;col<numCols;col++){
			unsigned int offX=static_cast<unsigned int>(col*10);
			unsigned int offY=static_cast<unsigned int>(row*15);
			for(unsigned int y=0;y<15;y++){
				for(unsigned int x=0;x<10;x++){
					nnInput[y*10+x]=(double)bitmapPixels[bytesPerRow * (offY+y) + offX + x]/255.0;
				}
			}
			const double* nnOut=genann_run(ann, nnInput);
			unsigned int bestIndex=0;
			for(unsigned int i=0;i<37;i++){
				if(nnOut[i]>nnOut[bestIndex])
					bestIndex=i;
			}
            
            [res appendString:[NSString stringWithFormat:@"%c", alphabet[bestIndex]]];
		}
		if(row!=numRows-1)
			[res appendString:@"\n"];
	}
    free(bitmapPixels);
	genann_free(ann);
    return res;
}

NSString *recognizeMRZ(CGImage *input, CGRect *outBoundingRect, NSData *model)
{
    if (model == nil)
        return nil;
    CGImageRef binaryImage = nullptr;
    NSArray *charRects = binarizeAndFindCharacters(input, &binaryImage);
    if (!binaryImage) return nil;
    
    uint32_t width = 10 * (int)[charRects.firstObject count];
    uint32_t height = 15 * (int)charRects.count;
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceGray();
    if (!colorSpace) {
        CGImageRelease(binaryImage);
        return nil;
    }
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, width, colorSpace, kCGImageAlphaNone);
    CGColorSpaceRelease(colorSpace);
    if (!context) {
        CGImageRelease(binaryImage);
        return nil;
    }

    CGRect bounds = CGRectNull;
    int x, y = 0;
    for (NSArray *line in charRects)
    {
        x = 0;
        for (NSValue *v in line)
        {
            CGRect rect = v.rectValue;
            if (outBoundingRect) {
                CGRect sourceRect = rect;
                sourceRect.origin.y = CGImageGetHeight(input) - CGRectGetMaxY(rect);
                bounds = CGRectUnion(bounds, sourceRect);
            }
            CGRect dest = CGRectMake(x * 10, y * 15, 10, 15);
            CGImageRef charImage = CGImageCreateWithImageInRect(binaryImage, rect);
            if (!charImage) {
                CGContextRelease(context);
                CGImageRelease(binaryImage);
                return nil;
            }
            CGContextDrawImage(context, dest, charImage);
            CGImageRelease(charImage);
            
            x++;
        }
        y++;
    }
    CGImageRelease(binaryImage);
    CGImageRef charsImageRef = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if (!charsImageRef) return nil;

    NSString *result = performRecognition(charsImageRef, (int)charRects.count, (int)[charRects.firstObject count], model);
    if (result != nil && outBoundingRect != NULL)
    {
        *outBoundingRect = bounds;
    }
    CGImageRelease(charsImageRef);
    return result;
}
